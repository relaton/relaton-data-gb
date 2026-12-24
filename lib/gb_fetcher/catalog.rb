# frozen_string_literal: true

require "moxml"
require "relaton/gb"
require "relaton/gb/gb_scraper"

module GbFetcher
  # Enumerates the national standards catalogue on openstd.samr.gov.cn.
  #
  # The portal's std_list page lists every national standard in a
  # result_list table, filtered by type (`p.p1`): 1 mandatory (GB),
  # 2 recommended (GB/T), 3 guidance technical documents (GB/Z). The
  # foreign-language versions (p.p1=6) are translations of the same
  # documents and are out of scope, as are the sector/social standards
  # (the GB flavor's other portals).
  #
  # Paging is `page`/`pageSize`; the page's own JS carries the page count
  # (`var count = N` — pages, not rows). Each row gives the 32-hex hcno that
  # keys the detail page (`newGbInfo?hcno=`), the code, the status and the
  # release date — the same fields GbScraper.scrape_page reads. The rows are
  # turned into Relaton::Gb::Hit objects whose `item` delegates to
  # GbScraper.scrape_doc, so per-page parsing stays in the gem.
  module Catalog
    BASE_URL = "https://openstd.samr.gov.cn/bzgk/std/std_list".freeze
    # p.p1 filter values: 1 mandatory (GB), 2 recommended (GB/T),
    # 3 guidance technical documents (GB/Z).
    TYPES = [1, 2, 3].freeze
    # 200 rows is the largest page the portal answers quickly (a 1000-row
    # page takes minutes).
    PAGE_SIZE = 200
    # The portal is slow per page (tens of seconds), so the remaining pages
    # of a type are fetched concurrently rather than one after another.
    PAGE_WORKERS = 6
    ROW_XPATH = "//table[contains(@class, 'result_list')]/tbody[2]/tr".freeze
    PAGES_RE = /var count = (\d+)/.freeze
    PID_RE = /[0-9A-F]+/.freeze

    module_function

    # Yield each listing page as `(type, page, pages, hits)`.
    # `pages` is nil when the page did not carry the page count; the walk
    # then stops on the first page with no rows.
    #
    # Page 1 of each type is fetched first (it carries the page count); the
    # rest of that type's pages are fetched in `workers` concurrent threads
    # and yielded as they arrive.
    #
    # @param types [Array<Integer>]
    # @param workers [Integer]
    # @yieldparam type [Integer] the p.p1 filter value
    # @yieldparam page [Integer] the 1-based page number
    # @yieldparam pages [Integer, nil] total pages
    # @yieldparam hits [Array<Relaton::Gb::Hit>]
    def each_page(types: TYPES, workers: PAGE_WORKERS)
      return enum_for(:each_page, types: types, workers: workers) unless block_given?

      types.each do |type|
        html = Http.get(page_url(type, 1))
        pages = page_count(html)
        yield type, 1, pages, parse_hits(html)
        next unless pages && pages > 1

        each_remaining_page(type, pages, workers) do |page, hits|
          yield type, page, pages, hits
        end
      end
    end

    # Yield pages 2..pages of one type concurrently.
    #
    # @param type [Integer]
    # @param pages [Integer]
    # @param workers [Integer]
    # @yieldparam page [Integer]
    # @yieldparam hits [Array<Relaton::Gb::Hit>]
    def each_remaining_page(type, pages, workers)
      tasks = Queue.new
      (2..pages).each { |page| tasks << page }
      tasks.close
      results = Queue.new
      threads = Array.new(workers) do
        Thread.new do
          # Queue#close makes pop return nil once the task queue drains.
          while (page = tasks.pop)
            begin
              html = Http.get(page_url(type, page))
              results << [page, parse_hits(html)]
            rescue StandardError => e
              results << [page, e]
            end
          end
        end
      end

      remaining = pages - 1
      remaining.times do
        page, payload = results.pop
        raise payload if payload.is_a?(Exception)

        yield page, payload
      end
      threads.each(&:join)
    end

    # Yield every hit from every listing page.
    #
    # @param types [Array<Integer>]
    # @yieldparam hit [Relaton::Gb::Hit]
    def each_hit(types: TYPES)
      return enum_for(:each_hit, types: types) unless block_given?

      each_page(types: types) do |_type, _page, _pages, hits|
        hits.each { |hit| yield hit }
      end
    end

    # @param type [Integer]
    # @param page [Integer]
    # @return [String]
    def page_url(type, page)
      "#{BASE_URL}?page=#{page}&pageSize=#{PAGE_SIZE}" \
        "&p.p1=#{type}&p.p90=circulation_date&p.p91=desc"
    end

    # @param html [String]
    # @return [Integer, nil] the listing's page count
    def page_count(html)
      match = html.match(PAGES_RE)
      match && match[1].to_i
    end

    # @param html [String] a std_list page
    # @return [Array<Relaton::Gb::Hit>]
    def parse_hits(html)
      doc = Moxml.new.parse_html(html)
      rows = doc.xpath(ROW_XPATH)
      rows = rows.document_order if rows.respond_to?(:document_order)
      rows.filter_map { |row| parse_hit(row) }
    end

    # One result row: the code link's onclick carries the hcno, td[7] the
    # status and td[8] the release date — the columns GbScraper.scrape_page
    # reads.
    #
    # @param row [Moxml::Element]
    # @return [Relaton::Gb::Hit, nil]
    def parse_hit(row)
      ref = row.at_xpath("./td[2]/a")
      return unless ref

      docref = ref.text.to_s.strip
      pid = ref[:onclick].to_s[PID_RE].to_s
      return if docref.empty? || pid.empty?

      status = row.at_xpath("./td[7]")&.text&.strip
      release = row.at_xpath("./td[8]")&.text&.strip
      Relaton::Gb::Hit.new(
        pid: pid, docref: docref, scraper: Relaton::Gb::GbScraper,
        status: status, release_date: release.to_s.empty? ? nil : release,
      )
    end
  end
end
