# frozen_string_literal: true

require "cgi"
require "moxml"
require "pubid"
require "relaton/gb"

module GbFetcher
  # The engineering-construction national standards (工程建设国家标准 — the
  # GB/GB-T/GB-Z 5xxxx series) are outside openstd.samr.gov.cn's system,
  # which states that 工程建设 standards are not included there. jianbiaoku.com
  # (建标库) publishes them; this module enumerates them from its category
  # listings and builds one Relaton::Gb::Item per book from the book page's
  # metadata and the first chapter's preamble. Only bibliographic metadata is
  # recorded — designation, title, publication date, approving ministry and
  # the source URL — never the standard's text.
  module Jianbiaoku
    BASE_URL = "http://www.jianbiaoku.com".freeze
    # 国家规范 subcategories: 建筑专业 (117), 暖通空调 (118), 城市规划 (119),
    # 结构专业 (120), 给水排水 (121), 道路桥梁 (122), 电气专业 (123),
    # 消防专业 (167), 国土空间 (887).
    STANDARD_CATEGORIES = [117, 118, 119, 120, 121, 122, 123, 167, 887].freeze
    # 施工验收 subcategories: 建筑专业 (172), 结构专业 (178), 给水排水 (179),
    # 电气专业 (180), 暖通空调 (181), 道路桥梁 (306), 消防专业 (307).
    ACCEPTANCE_CATEGORIES = [172, 178, 179, 180, 181, 306, 307].freeze
    CATEGORIES = (STANDARD_CATEGORIES + ACCEPTANCE_CATEGORIES).freeze
    # A GB/GB-T/GB-Z designation in the 5xxxx engineering-construction number
    # range: "GB 50016-2014（2018年版）", "GB/T 50378-2019", "GB 55016-2021".
    ENGINEERING_RE = /\AGB(?:\/T|\/Z)?\s*5\d{4}(?:[.\-]\d+)*\s*[-—－]\s*\d{4}/.freeze
    # Seconds between requests to jianbiaoku.com: the site publishes no rate
    # limit, so the crawler paces itself. GB_JIANBIAOKU_PACE overrides it.
    PACE = Float(ENV["GB_JIANBIAOKU_PACE"] || 0.5)
    # Listing pages answer in several seconds each (the site is slow, not
    # rate-limiting: the crawler and browser user-agents time alike), so a
    # category's remaining pages are fetched concurrently.
    PAGE_WORKERS = 4
    # The approving ministries an engineering-construction standard's preamble
    # names, longest match first ("住房和城乡建设部" contains "建设部").
    PUBLISHERS = [
      ["住房和城乡建设部",
       "中华人民共和国住房和城乡建设部",
       "Ministry of Housing and Urban-Rural Development of the People's Republic of China"],
      ["住房城乡建设部",
       "中华人民共和国住房和城乡建设部",
       "Ministry of Housing and Urban-Rural Development of the People's Republic of China"],
      ["建设部",
       "中华人民共和国建设部",
       "Ministry of Construction of the People's Republic of China"],
    ].freeze

    # One row of a category listing: the book id, its title and designation
    # (as the site prints it, e.g. "GB 50016-2014（2018年版）"), and the site's
    # last-update date.
    Book = Data.define(:id, :title, :designation, :updated_at)

    module_function

    # @param category [Integer]
    # @param page [Integer]
    # @return [String]
    def page_url(category, page)
      "#{BASE_URL}/webarbs/list/#{category}/#{page}.shtml"
    end

    # @param id [String, Integer]
    # @return [String]
    def book_url(id)
      "#{BASE_URL}/webarbs/book/#{id}.shtml"
    end

    # @param id [String, Integer]
    # @param chapter_id [String, Integer]
    # @return [String]
    def chapter_url(id, chapter_id)
      "#{BASE_URL}/webarbs/book/#{id}/#{chapter_id}.shtml"
    end

    # GET with the shared crawler HTTP client, paced, decoded to UTF-8.
    def get(url)
      sleep PACE if PACE.positive?
      utf8(Http.get(url))
    end

    # The site serves UTF-8 HTML and Net::HTTP hands the body over as
    # ASCII-8BIT; the parser's regexes (and Moxml) need UTF-8.
    #
    # @param body [String]
    # @return [String]
    def utf8(body)
      body.to_s.dup.force_encoding(Encoding::UTF_8).scrub
    end

    # @param html [String] a category listing page
    # @return [Integer, nil] the listing's page count
    def page_count(html)
      html[/data-page-count="(\d+)"/, 1]&.to_i
    end

    # @param html [String] a category listing page
    # @return [Array<Book>]
    def parse_list(html)
      doc = Moxml.new.parse_html(html)
      doc.xpath("//div[contains(@class, 'book_item')]").filter_map do |item|
        link = item.at_xpath("./span[contains(@class, 'book_name')]/a")
        id = link&.[](:href).to_s[%r{/webarbs/book/(\d+)\.shtml}, 1]
        next unless id

        Book.new(
          id: id,
          title: link.text.to_s.strip,
          designation: item.at_xpath("./span[contains(@class, 'book_version')]")&.text.to_s.strip,
          updated_at: item.at_xpath("./span[contains(@class, 'book_date')]")&.text.to_s.strip,
        )
      end
    end

    # Yield every book of the category listings, page by page. Categories
    # overlap (a fire-safety standard is in both 建筑专业 and 消防专业), so
    # callers dedupe by book id. Page 1 of a category is fetched first (it
    # carries the page count); the rest are fetched in `workers` threads.
    #
    # @param categories [Array<Integer>]
    # @param workers [Integer]
    # @yieldparam book [Book]
    def each_book(categories: CATEGORIES, workers: PAGE_WORKERS)
      return enum_for(:each_book, categories: categories, workers: workers) unless block_given?

      categories.each do |category|
        html = get(page_url(category, 1))
        pages = page_count(html) || 1
        parse_list(html).each { |book| yield book }
        next if pages < 2

        each_remaining_page(category, pages, workers) do |books|
          books.each { |book| yield book }
        end
      end
    end

    # Yield the parsed books of pages 2..pages of one category concurrently.
    #
    # @param category [Integer]
    # @param pages [Integer]
    # @param workers [Integer]
    # @yieldparam books [Array<Book>]
    def each_remaining_page(category, pages, workers)
      tasks = Queue.new
      (2..pages).each { |page| tasks << page }
      tasks.close
      results = Queue.new
      threads = Array.new(workers) do
        Thread.new do
          # Queue#close makes pop return nil once the task queue drains.
          while (page = tasks.pop)
            begin
              results << parse_list(get(page_url(category, page)))
            rescue StandardError => e
              results << e
            end
          end
        end
      end
      (pages - 1).times do
        payload = results.pop
        raise payload if payload.is_a?(Exception)

        yield payload
      end
      threads.each(&:join)
    end

    # Whether a designation is a GB engineering-construction standard number
    # (GB/GB-T/GB-Z 5xxxx).
    #
    # @param designation [String]
    # @return [Boolean]
    def engineering?(designation)
      ENGINEERING_RE.match?(designation.to_s.strip)
    end

    # The base designation as pubid reads it: "GB 50016-2014（2018年版）" →
    # `Pubid::Gb::Identifier` for "GB 50016-2014" (the site's edition notes in
    # parentheses are not part of the identifier). Nil for a designation that
    # is not an engineering-construction GB number or that pubid cannot read.
    #
    # @param designation [String]
    # @return [Pubid::Gb::Identifier, nil]
    def pubid_of(designation)
      match = ENGINEERING_RE.match(designation.to_s.strip)
      return unless match

      base = match[0].sub(/\A(GB(?:\/T|\/Z)?)\s*/, '\1 ')
      ::Pubid::Gb::Identifier.parse(base)
    rescue StandardError
      nil
    end

    # The metadata the book page's `<meta>` tags carry: the Chinese title and
    # the printed designation (with edition note). Also returns the first TOC
    # chapter link, whose page holds the preamble.
    #
    # @param html [String] a book page
    # @param book_id [String] the book id to match the chapter link against
    # @return [Hash{Symbol => String, nil}] :title, :designation, :chapter_id
    def parse_book(html, book_id)
      doc = Moxml.new.parse_html(html)
      keywords = doc.at_xpath("//meta[@name='keywords']")&.[](:content).to_s
      description = doc.at_xpath("//meta[@name='description']")&.[](:content).to_s
      title, designation = keywords.split(/[,，]/, 2).map { |part| part.to_s.strip }
      if title.to_s.empty? || designation.to_s.empty?
        designation ||= description[/GB(?:\/T|\/Z)?\s*\d+(?:\.\d+)*\s*[-—－]\s*\d{4}(?:（\d{4}年版）)?/]
        title ||= description.sub(/\[[^\]]*\]/, "").sub(designation.to_s, "").strip
      end
      designation = designation.to_s.sub(/\A(GB(?:\/T|\/Z)?)\s*/, '\1 ').strip
      chapter_id = html[%r{/webarbs/book/#{Regexp.escape(book_id.to_s)}/(\d+)\.shtml}, 1]
      { title: title, designation: designation.empty? ? nil : designation, chapter_id: chapter_id }
    end

    # The visible text of a chapter page's content container, whitespace-
    # normalized. Read from the parsed DOM (Moxml), never by stripping tags
    # with a regexp.
    #
    # @param html [String]
    # @return [String]
    def text_of(html)
      node = Moxml.new.parse_html(html)
                 .at_xpath("//div[contains(@class, 'book-content-text')]")
      return "" unless node

      CGI.unescapeHTML(node.text.to_s).gsub(/[[:space:]]+/, " ").strip
    end

    # The publication date from a standard's preamble: the approving
    # ministry's announcement signature ("中华人民共和国住房和城乡建设部2017年5月27日"),
    # else the implementation date (施行日期) the preamble states.
    #
    # @param text [String] the first chapter's text
    # @return [String, nil] ISO date YYYY-MM-DD
    def published_on(text)
      match = text.match(/(?:住房和城乡建设部|住房城乡建设部|建设部)\s*(\d{4})\s*年\s*(\d{1,2})\s*月\s*(\d{1,2})\s*日/) ||
              text.match(/(?:施行日期|实施日期)[，,：:\s]*(\d{4})\s*年\s*(\d{1,2})\s*月\s*(\d{1,2})\s*日/) ||
              text.match(/自\s*(\d{4})\s*年\s*(\d{1,2})\s*月\s*(\d{1,2})\s*日起(?:实施|施行)/)
      iso_date(match)
    end

    # @param match [MatchData, nil]
    # @return [String, nil]
    def iso_date(match)
      return unless match

      year, month, day = match.captures.map(&:to_i)
      return unless (1..12).cover?(month) && (1..31).cover?(day)

      format("%04d-%02d-%02d", year, month, day)
    end

    # The approving ministry the preamble names, as [zh, en]; nil when the
    # text names none of the known ministries.
    #
    # @param text [String]
    # @return [Array<String>, nil]
    def publisher_of(text)
      match = PUBLISHERS.find { |key, _zh, _en| text.include?(key) }
      match && match[1, 2]
    end

    # The Relaton item for one jianbiaoku book.
    #
    # @param docid [Pubid::Gb::Identifier] the base designation
    # @param title [String] the Chinese title
    # @param designation [String] the site's full printed designation
    # @param published [String, nil] ISO date
    # @param publisher [Array<String>, nil] [zh, en]
    # @param source [String] the book page URL
    # @return [Relaton::Gb::ItemData]
    def build_item(docid:, title:, designation:, published: nil, publisher: nil, source:)
      docids = [Relaton::Gb::Docidentifier.new(content: docid.to_s, type: "Chinese Standard", primary: true)]
      printed = designation.to_s.strip
      if !printed.empty? && printed != docid.to_s
        docids << Relaton::Gb::Docidentifier.new(content: printed, type: "Chinese Standard")
      end

      mandate = { "T" => "recommended", "Z" => "guidelines" }.fetch(docid.mandate, "mandatory")
      ext = Relaton::Gb::Ext.new(
        doctype: Relaton::Gb::Doctype.new(content: "standard"),
        gbtype: Relaton::Gb::GbType.new(scope: "national", prefix: "GB_national",
                                        mandate: mandate,
                                        topic: "engineering-and-construction"),
        flavor: "gb",
        structuredidentifier: Relaton::Gb::StructuredIdentifier.new(
          type: "Chinese Standard",
          project_number: Relaton::Gb::ProjectNumber.new(origyr: docid.year,
                                                         content: docid.to_s),
        ),
        plannumber: docid.exclude(:year).to_s,
      )

      Relaton::Gb::ItemData.new(
        type: "standard",
        docidentifier: docids,
        title: Relaton::Bib::Title.from_string(title, "zh", "Hans"),
        contributor: contributor_of(publisher),
        date: published ? [Relaton::Bib::Date.new(type: "published", at: published)] : [],
        source: [Relaton::Bib::Uri.new(type: "src", content: source)],
        language: ["zh"],
        script: ["Hans"],
        ext: ext,
      )
    end

    # @param publisher [Array<String>, nil] [zh, en]
    # @return [Array<Relaton::Bib::Contributor>]
    def contributor_of(publisher)
      return [] unless publisher

      names = publisher.filter_map.with_index do |content, i|
        next if content.to_s.empty?

        Relaton::Bib::TypedLocalizedString.new(language: i.zero? ? "zh" : "en",
                                               content: content)
      end
      org = Relaton::Bib::Organization.new(name: names)
      role = Relaton::Bib::Contributor::Role.new(type: "publisher")
      [Relaton::Bib::Contributor.new(organization: org, role: [role])]
    end
  end
end
