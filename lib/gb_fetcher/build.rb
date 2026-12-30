# frozen_string_literal: true

require "relaton/gb"
require "relaton/gb/gb_scraper"

module GbFetcher
  # Crawls the openstd national-standards catalogue into data/*.yaml, one
  # file per document, and adds every document to the Pubid::Gb index. All
  # per-page parsing is delegated to Relaton::Gb::GbScraper (the gem's
  # scraper); this module only enumerates the catalogue, fetches each hit's
  # detail page in a bounded worker pool, persists what the scraper builds,
  # and warns-and-skips a page that fails to build an item, so one bad page
  # never aborts a crawl.
  module Build
    # Detail pages are slow (seconds each) and the portal answers concurrent
    # requests fine; a bounded pool brings a ~70k-document crawl from days
    # to hours. `GB_FETCHER_WORKERS` overrides it.
    DEFAULT_WORKERS = (ENV["GB_FETCHER_WORKERS"] || 24).to_i
    ATTEMPTS = 3
    # A prune needs a near-complete crawl to be safe: a run that stops early
    # must leave data/ as it was rather than commit a mass deletion.
    PRUNE_RATIO = 0.9

    module_function

    # @param store [YamlStore]
    # @param index [Indexer]
    # @param types [Array<Integer>] the catalogue p.p1 filter values to crawl
    # @param limit [Integer, nil] stop after this many documents (partial crawl)
    # @param workers [Integer] concurrent detail fetches
    # @param prune [Boolean] delete data files this run did not write (full crawl)
    # @param keep [Array<String>] absolute paths of records another source
    #   wrote in this run (the official GB 5xxxx source); kept from the prune
    # @return [Integer] documents written
    def run(store: YamlStore.new("data"), index: Indexer.new,
            types: Catalog::TYPES, limit: nil, workers: DEFAULT_WORKERS,
            page_workers: Catalog::PAGE_WORKERS, prune: false, keep: [])
      configure_agent
      seen = {}
      written = []
      count = 0
      Catalog.each_page(types: types, workers: page_workers) do |type, page, pages, hits|
        hits = dedupe(hits, seen)
        hits = hits.first(limit - count) if limit
        fetch_batch(hits, workers).each do |docref, yaml|
          slug = slug(docref)
          written << store.write(slug, yaml)
          count += 1
          index.add(docref, store.relative_path(slug))
        end
        warn "type #{type} page #{page}/#{pages || "?"}: #{count} document(s)"
        break if limit && count >= limit
      end
      index.save
      prune_stale(store, written + keep) if prune
      count
    end

    # @param docref [String]
    # @return [String] the file base name (same shape as Core::DataFetcher)
    def slug(docref)
      docref.to_s.downcase.gsub(/[.,\s\/:()\-—]+/, "-").delete_suffix("-")
    end

    # Point the gem's scraper agent at a UA that names this crawler and at
    # timeouts that survive the portal's slow answers.
    def configure_agent
      agent = Relaton::Gb::GbScraper.agent
      agent.user_agent = Http::USER_AGENT
      agent.open_timeout = Http::OPEN_TIMEOUT
      agent.read_timeout = Http::READ_TIMEOUT
    end

    # Deduplicate hits by docref across listing pages: the catalogue can list
    # a code more than once (a withdrawn and a current row), and one file
    # must hold one document.
    def dedupe(hits, seen)
      hits.each_with_object([]) do |hit, out|
        next if seen.key?(hit.docref)

        seen[hit.docref] = true
        out << hit
      end
    end

    # Fetch every hit's detail page through the gem's scraper in a bounded
    # worker pool.
    #
    # @param hits [Array<Relaton::Gb::Hit>]
    # @param workers [Integer]
    # @return [Array<Array(String, String)>] [docref, yaml] pairs
    def fetch_batch(hits, workers)
      queue = Queue.new
      hits.each { |hit| queue << hit }
      workers.times { queue << nil }

      results = Queue.new
      threads = Array.new(workers) do
        Thread.new do
          while (hit = queue.pop)
            result = fetch_one(hit)
            results << result if result
          end
        end
      end
      threads.each(&:join)

      out = []
      out << results.pop until results.empty?
      out
    end

    # @param hit [Relaton::Gb::Hit]
    # @return [Array(String, String), nil] [docref, yaml]; nil when the page
    #   could not be fetched or built
    def fetch_one(hit)
      attempts = 0
      begin
        item = hit.item # GbScraper.scrape_doc — the gem parses the page
        item.fetched = nil # no crawl date: unchanged records stay byte-identical
        normalize_ccs(item)
        normalize_ics(item)
        [hit.docref, item.to_yaml]
      rescue StandardError => e
        attempts += 1
        if attempts < ATTEMPTS
          sleep attempts
          retry
        end
        warn "Error processing #{hit.docref} (#{hit.pid}): #{e.message}"
        nil
      end
    end

    # The portal's CCS column occasionally prints a code the cnccs reference
    # data cannot resolve: lower case ("k04", "a18") or a code missing from
    # the dataset ("L49", "LO6"). The gem's CCS#text looks the code up
    # through cnccs while the item is serialized, and cnccs raises for an
    # unknown code. CCS codes are upper-case by definition, so upper-case
    # the code; a code still unknown to cnccs is dropped from the record
    # (the document is still written, without its classification).
    #
    # A page whose CCS field is blank yields one entry with an empty code,
    # which serializes as `ccs: []` and does not round-trip (re-serializing
    # the record omits the empty list). Drop a blank-code entry too.
    #
    # @param item [Relaton::Gb::ItemData]
    def normalize_ccs(item)
      ccs = item.ext&.ccs
      return unless ccs.is_a?(Array)

      ccs.each do |entry|
        entry.code = entry.code.upcase if entry.code.is_a?(String)
      end
      item.ext.ccs = ccs.select { |entry| ccs_resolvable?(entry.code) }
    end

    def ccs_resolvable?(code)
      return false unless code.is_a?(String) && !code.strip.empty?

      require "cnccs"
      Cnccs.fetch(code)
      true
    rescue StandardError
      false
    end

    # Some detail pages leave the ICS field empty; the scraper then builds an
    # ICS with a blank code, which serializes as `ics: []` and does not
    # round-trip (re-serializing the record omits the empty list). Drop the
    # blank-code entry before writing.
    #
    # @param item [Relaton::Gb::ItemData]
    def normalize_ics(item)
      ics = item.ext&.ics
      return unless ics.is_a?(Array)

      item.ext.ics = ics.reject { |entry| entry.code.to_s.strip.empty? }
    end

    # Delete data files this run did not write, but only when the run wrote
    # at least PRUNE_RATIO of the existing corpus: a crawl that stopped early
    # (a listing page failed, a partial run) leaves data/ as it was rather
    # than committing a mass deletion.
    #
    # @param store [YamlStore]
    # @param written [Array<String>] absolute paths
    # @return [Array<String>] deleted paths
    def prune_stale(store, written)
      existing = store.files
      return [] if existing.empty?

      kept = existing.count { |file| written.include?(file) }
      if kept < existing.size * PRUNE_RATIO
        warn "prune skipped: #{kept}/#{existing.size} written " \
             "(threshold #{(existing.size * PRUNE_RATIO).ceil})"
        return []
      end

      stale = existing - written
      stale.each { |file| File.delete(file) }
      warn "pruned #{stale.size} stale file(s)" unless stale.empty?
      stale
    end
  end
end
