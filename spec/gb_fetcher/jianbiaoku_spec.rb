# frozen_string_literal: true

require "relaton/gb"

RSpec.describe GbFetcher::Jianbiaoku do
  fixtures = File.expand_path("../fixtures", __dir__)
  let(:list_html) { File.read(File.join(fixtures, "jianbiaoku_list117.html"), encoding: "UTF-8") }
  let(:book_html) { File.read(File.join(fixtures, "jianbiaoku_book108603.html"), encoding: "UTF-8") }
  let(:chapter_html) { File.read(File.join(fixtures, "jianbiaoku_chapter108603.html"), encoding: "UTF-8") }

  describe "URLs" do
    it "addresses category listings, book pages and chapters" do
      expect(described_class.page_url(117, 2)).to eq "http://www.jianbiaoku.com/webarbs/list/117/2.shtml"
      expect(described_class.book_url("108603")).to eq "http://www.jianbiaoku.com/webarbs/book/108603.shtml"
      expect(described_class.chapter_url("108603", 3206053))
        .to eq "http://www.jianbiaoku.com/webarbs/book/108603/3206053.shtml"
    end
  end

  describe ".get" do
    it "decodes the response body to UTF-8" do
      stub_const("GbFetcher::Jianbiaoku::PACE", 0)
      allow(GbFetcher::Http).to receive(:get).and_return("工业建筑".b)
      body = described_class.get("http://example.test")
      expect(body.encoding).to eq Encoding::UTF_8
      expect(body).to eq "工业建筑"
    end
  end

  describe ".page_count" do
    it "reads the listing's page count" do
      expect(described_class.page_count(list_html)).to eq 40
    end

    it "returns nil when the count is absent" do
      expect(described_class.page_count("<html></html>")).to be_nil
    end
  end

  describe ".parse_list" do
    it "reads id, title, designation and update date from each book_item row" do
      books = described_class.parse_list(list_html)
      expect(books.size).to eq 28
      expect(books.first.id).to eq "172638"
      fire = books.find { |book| book.id == "56160" }
      expect(fire.title).to eq "建筑设计防火规范[附条文说明]"
      expect(fire.designation).to eq "GB 50016-2014（2018年版）"
      expect(fire.updated_at).to eq "2024-06-21"
    end

    it "returns an empty list for a listing with no book_item rows" do
      expect(described_class.parse_list("<html><body></body></html>")).to eq []
    end
  end

  describe ".engineering?" do
    it "accepts the GB/GB-T/GB-Z 5xxxx engineering-construction designations" do
      expect(described_class.engineering?("GB 50016-2014（2018年版）")).to be true
      expect(described_class.engineering?("GB/T 50378-2019")).to be true
      expect(described_class.engineering?("GB 55016-2021")).to be true
    end

    it "rejects other designations" do
      expect(described_class.engineering?("GB 5083-2023")).to be false
      expect(described_class.engineering?("GB/T 16675.1-2012")).to be false
      expect(described_class.engineering?("JGJ/T 139-2020")).to be false
      expect(described_class.engineering?("2019年11月")).to be false
    end
  end

  describe ".pubid_of" do
    it "drops the edition note and normalizes the designation through pubid" do
      expect(described_class.pubid_of("GB50016-2014（2018年版）").to_s).to eq "GB 50016-2014"
      expect(described_class.pubid_of("GB 50516-2010（2021年版）").to_s).to eq "GB 50516-2010"
      expect(described_class.pubid_of("GB/T 50378-2019").to_s).to eq "GB/T 50378-2019"
    end

    it "returns nil for a designation that is not an engineering GB number" do
      expect(described_class.pubid_of("JGJ 64-2017")).to be_nil
      expect(described_class.pubid_of("GB 48014-2026")).to be_nil
    end
  end

  describe ".parse_book" do
    it "reads the title, designation and first chapter link" do
      page = described_class.parse_book(book_html, "108603")
      expect(page[:title]).to eq "工业建筑节能设计统一标准"
      expect(page[:designation]).to eq "GB 51245-2017"
      expect(page[:chapter_id]).to eq "3206053"
    end
  end

  describe ".published_on and .publisher_of" do
    let(:text) { described_class.text_of(chapter_html) }

    it "reads the announcement date and the approving ministry from the preamble" do
      expect(described_class.published_on(text)).to eq "2017-05-27"
      expect(described_class.publisher_of(text)).to eq [
        "中华人民共和国住房和城乡建设部",
        "Ministry of Housing and Urban-Rural Development of the People's Republic of China",
      ]
    end

    it "falls back to the implementation date when no announcement date is present" do
      expect(described_class.published_on("施行日期，2018年1月1日")).to eq "2018-01-01"
      expect(described_class.published_on("自2018年10月1日起实施")).to eq "2018-10-01"
    end

    it "returns nil for a date or ministry it cannot read" do
      expect(described_class.published_on("no date here")).to be_nil
      expect(described_class.publisher_of("no ministry here")).to be_nil
    end
  end

  describe ".build_item" do
    let(:docid) { described_class.pubid_of("GB 51245-2017") }
    let(:item) do
      described_class.build_item(
        docid: docid,
        title: "工业建筑节能设计统一标准",
        designation: "GB 51245-2017",
        published: "2017-05-27",
        publisher: [
          "中华人民共和国住房和城乡建设部",
          "Ministry of Housing and Urban-Rural Development of the People's Republic of China",
        ],
        source: described_class.book_url("108603"),
      )
    end

    it "builds a Relaton::Gb::ItemData that round-trips through YAML" do
      yaml = item.to_yaml
      expect(Relaton::Gb::Item.from_yaml(yaml).to_yaml).to eq yaml
    end

    it "carries the designation, title, date, publisher and source" do
      expect(item.docidentifier.first.content).to eq "GB 51245-2017"
      expect(item.docidentifier.first.primary).to be true
      expect(item.title.map(&:content)).to include "工业建筑节能设计统一标准"
      expect(item.date.first.at.to_s).to eq "2017-05-27"
      expect(item.contributor.first.organization.name.first.content).to eq "中华人民共和国住房和城乡建设部"
      expect(item.source.first.content).to eq "http://www.jianbiaoku.com/webarbs/book/108603.shtml"
    end

    it "marks the record as a national engineering-and-construction standard" do
      expect(item.ext.gbtype.scope).to eq "national"
      expect(item.ext.gbtype.mandate).to eq "mandatory"
      expect(item.ext.gbtype.topic).to eq "engineering-and-construction"
      expect(item.ext.plannumber).to eq "GB 51245"
      expect(item.ext.structuredidentifier.project_number.origyr).to eq "2017"
    end

    it "keeps the printed edition designation as a secondary identifier" do
      item = described_class.build_item(
        docid: described_class.pubid_of("GB 50016-2014（2018年版）"),
        title: "建筑设计防火规范", designation: "GB 50016-2014（2018年版）",
        source: described_class.book_url("56160"),
      )
      expect(item.docidentifier.map(&:content)).to eq ["GB 50016-2014", "GB 50016-2014（2018年版）"]
      expect(item.docidentifier.first.primary).to be true
      expect(item.docidentifier.last.primary).to be_falsey
      item = described_class.build_item(
        docid: described_class.pubid_of("GB/T 50378-2019"),
        title: "绿色建筑评价标准", designation: "GB/T 50378-2019",
        source: described_class.book_url("1"),
      )
      expect(item.ext.gbtype.mandate).to eq "recommended"
      expect(item.ext.gbtype.prefix).to eq "GB_national"
    end
  end

  describe ".each_book" do
    def row(id, title, designation)
      %(<div class="book_item"><span class="book_name"><a href="/webarbs/book/#{id}.shtml">#{title}</a></span>) +
        %(<span class="book_version">#{designation}</span><span class="book_date">2024-01-01</span></div>)
    end

    it "walks every page of every category it is given" do
      page1 = row(1, "A", "GB 50016-2014") + row(2, "B", "GB 50017-2017") + %(<div class="pages_bar" data-page-count="2"></div>)
      page2 = row(3, "C", "GB/T 50378-2019")
      urls = []
      allow(described_class).to receive(:get) do |url|
        urls << url
        url.end_with?("/list/117/1.shtml") ? page1 : page2
      end
      books = described_class.each_book(categories: [117], workers: 1).to_a
      expect(books.map(&:id)).to eq %w[1 2 3]
      expect(urls).to contain_exactly(
        "http://www.jianbiaoku.com/webarbs/list/117/1.shtml",
        "http://www.jianbiaoku.com/webarbs/list/117/2.shtml",
      )
    end
  end
end
