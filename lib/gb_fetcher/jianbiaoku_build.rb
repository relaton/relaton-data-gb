# frozen_string_literal: true

require "relaton/gb"

module GbFetcher
  # Crawls the jianbiaoku.com engineering-construction standards (GB/GB-T/GB-Z
  # 5xxxx) into data/*.yaml and adds each document to the Pubid::Gb index. A
  # book whose record already exists (the data file's source names its book
  # page) is not fetched again unless `refresh: true`: the daily crawl re-reads
  # only the category listings, then fetches the books it has not seen.
  module JianbiaokuBuild
    # Book pages answer in seconds each; a bounded pool keeps the first crawl
    # (every book) within a couple of hours alongside the openstd crawl.
    DEFAULT_WORKERS = (ENV["GB_JIANBIAOKU_WORKERS"] || 6).to_i

    module_function

    # @param store [YamlStore]
    # @param index [Indexer]
    # @param refresh [Boolean] re-fetch books already in the store
    # @param limit [Integer, nil] stop after this many books (partial crawl)
    # @param workers [Integer] concurrent book fetches
    # @param categories [Array<Integer>] the listing categories to walk
    # @return [Array<String>] absolute paths of every jianbiaoku record
    def run(store: YamlStore.new("data"), index: Indexer.new, refresh: false,
            limit: nil, workers: DEFAULT_WORKERS, categories: Jianbiaoku::CATEGORIES)
      selected = select_books(categories)
      selected = selected.first(limit) if limit
      written = []
      fetch_batch(selected, store, refresh, workers).each do |result|
        status, docref, slug, payload = result
        next if status == :failed

        path = status == :existing ? payload : store.write(slug, payload)
        written << path
        index.add(docref, store.relative_path(slug))
      end
      index.save
      written
    end

    # Enumerate the category listings, keep the engineering-construction
    # standards, and dedupe: one book id once, and one book per designation
    # (the newest listing row wins).
    #
    # @param categories [Array<Integer>]
    # @return [Array<Array(Jianbiaoku::Book, Pubid::Gb::Identifier)>]
    def select_books(categories)
      by_id = {}
      Jianbiaoku.each_book(categories: categories) do |book|
        next unless Jianbiaoku.engineering?(book.designation)

        by_id[book.id] ||= book
      end
      by_docid = {}
      by_id.each_value do |book|
        docid = Jianbiaoku.pubid_of(book.designation)
        next unless docid

        key = docid.to_s
        previous = by_docid[key]
        by_docid[key] = [book, docid] if previous.nil? || book.updated_at > previous[0].updated_at
      end
      by_docid.values
    end

    # Fetch the selected books in a bounded worker pool. Each thread builds
    # the YAML (or reports an existing record); the caller writes the files
    # and the index rows sequentially, so the store and index are touched by
    # one thread only.
    #
    # @param selected [Array<Array(Jianbiaoku::Book, Pubid::Gb::Identifier)>]
    # @param store [YamlStore]
    # @param refresh [Boolean]
    # @param workers [Integer]
    # @return [Array<Array(Symbol, String, String, String)>] results of
    #   `fetch_book`
    def fetch_batch(selected, store, refresh, workers)
      queue = Queue.new
      selected.each { |pair| queue << pair }
      workers.times { queue << nil }

      results = Queue.new
      threads = Array.new(workers) do
        Thread.new do
          while (pair = queue.pop)
            book, docid = pair
            results << fetch_book(book, docid, store, refresh)
          end
        end
      end
      threads.each(&:join)
      out = []
      out << results.pop until results.empty?
      out
    end

    # Fetch one book and build its YAML, or keep the record already in the
    # store.
    #
    # @param book [Jianbiaoku::Book]
    # @param docid [Pubid::Gb::Identifier]
    # @param store [YamlStore]
    # @param refresh [Boolean]
    # @return [Array] [:existing, docref, slug, path] |
    #   [:new, docref, slug, yaml] | [:failed]
    def fetch_book(book, docid, store, refresh)
      docref = docid.to_s
      slug = Build.slug(docref)
      path = store.path_for(slug)
      return [:existing, docref, slug, path] if !refresh && existing_record?(path, book.id)

      page = Jianbiaoku.parse_book(Jianbiaoku.get(Jianbiaoku.book_url(book.id)), book.id)
      text = if page[:chapter_id]
               Jianbiaoku.text_of(Jianbiaoku.get(Jianbiaoku.chapter_url(book.id, page[:chapter_id])))
             else
               ""
             end
      item = Jianbiaoku.build_item(
        docid: docid,
        title: clean_title(page[:title] || book.title),
        designation: page[:designation] || book.designation,
        published: Jianbiaoku.published_on(text),
        publisher: Jianbiaoku.publisher_of(text),
        source: Jianbiaoku.book_url(book.id),
      )
      item.fetched = nil
      [:new, docref, slug, item.to_yaml]
    rescue StandardError => e
      warn "Error processing jianbiaoku book #{book.id} (#{book.designation}): #{e.message}"
      [:failed]
    end

    # The title without the site's "[附条文说明]" note.
    #
    # @param title [String]
    # @return [String]
    def clean_title(title)
      title.to_s.sub(/\[[^\]]*\]/, "").strip
    end

    # Whether the data file already holds the record of this book (its source
    # URI names the book page).
    #
    # @param path [String]
    # @param book_id [String]
    # @return [Boolean]
    def existing_record?(path, book_id)
      File.exist?(path) &&
        File.read(path, encoding: "UTF-8").include?(Jianbiaoku.book_url(book_id))
    end
  end
end
