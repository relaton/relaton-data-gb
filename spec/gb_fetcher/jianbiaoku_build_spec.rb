# frozen_string_literal: true

require "relaton/gb"

RSpec.describe GbFetcher::JianbiaokuBuild do
  fixtures = File.expand_path("../fixtures", __dir__)
  let(:book_html) { File.read(File.join(fixtures, "jianbiaoku_book108603.html"), encoding: "UTF-8") }
  let(:chapter_html) { File.read(File.join(fixtures, "jianbiaoku_chapter108603.html"), encoding: "UTF-8") }

  def book(id, title, designation, updated_at: "2026-10-01")
    GbFetcher::Jianbiaoku::Book.new(id: id, title: title, designation: designation, updated_at: updated_at)
  end

  describe ".clean_title" do
    it "drops the site's attachment note" do
      expect(described_class.clean_title("工业建筑节能设计统一标准[附条文说明]"))
        .to eq "工业建筑节能设计统一标准"
    end
  end

  describe ".select_books" do
    it "keeps engineering-construction designations and dedupes by book id and designation" do
      books = [
        book("1", "建筑设计防火规范[附条文说明]", "GB 50016-2014（2018年版）", updated_at: "2024-06-21"),
        book("1", "建筑设计防火规范[附条文说明]", "GB 50016-2014（2018年版）", updated_at: "2024-06-21"),
        book("2", "建筑设计防火规范", "GB 50016-2014", updated_at: "2023-01-01"),
        book("3", "养老机构重大事故隐患判定准则", "GB 48014-2026"),
        book("4", "工业建筑节能设计统一标准[附条文说明]", "GB 51245-2017"),
      ]
      allow(GbFetcher::Jianbiaoku).to receive(:each_book) do |categories:, &block|
        expect(categories).to eq GbFetcher::Jianbiaoku::CATEGORIES
        books.each(&block)
      end
      selected = described_class.select_books(GbFetcher::Jianbiaoku::CATEGORIES)
      expect(selected.map { |_book, docid| docid.to_s }).to contain_exactly("GB 50016-2014", "GB 51245-2017")
    end
  end

  describe ".run" do
    around do |example|
      Dir.mktmpdir { |dir| Dir.chdir(dir) { example.run } }
    end

    before do
      Relaton::Index.reset_pool!
      allow(GbFetcher::Jianbiaoku).to receive(:each_book) do |categories:, &block|
        block.call book("108603", "工业建筑节能设计统一标准[附条文说明]", "GB 51245-2017")
      end
    end

    after { Relaton::Index.reset_pool! }

    def stub_pages
      allow(GbFetcher::Jianbiaoku).to receive(:get) do |url|
        case url
        when "http://www.jianbiaoku.com/webarbs/book/108603.shtml" then book_html
        when "http://www.jianbiaoku.com/webarbs/book/108603/3206053.shtml" then chapter_html
        else raise "unexpected fetch #{url}"
        end
      end
    end

    it "writes the record and keys index-v2 by Pubid::Gb" do
      stub_pages
      paths = described_class.run

      expect(paths.map { |p| File.basename(p) }).to eq ["gb-51245-2017.yaml"]
      yaml = File.read("data/gb-51245-2017.yaml", encoding: "UTF-8")
      expect(yaml).not_to include "fetched:"
      expect(yaml).to include "content: GB 51245-2017"
      expect(yaml).to include "工业建筑节能设计统一标准"
      expect(yaml).to include "at: '2017-05-27'"
      expect(yaml).to include "topic: engineering-and-construction"
      expect(Relaton::Gb::Item.from_yaml(yaml).to_yaml).to eq yaml

      rows = YAML.safe_load(File.read("index-v2.yaml"), permitted_classes: [Symbol])
      expect(rows.size).to eq 1
      expect(rows.first[:file]).to eq "data/gb-51245-2017.yaml"
      expect(rows.first[:id]).to include("_type" => "pubid:gb:standard", "publisher" => "GB",
                                         "number" => "51245", "year" => "2017")
    end

    it "keeps an existing record without fetching its pages again" do
      stub_pages
      described_class.run
      expect(GbFetcher::Jianbiaoku).to have_received(:get).twice

      described_class.run
      expect(GbFetcher::Jianbiaoku).to have_received(:get).twice
      expect(Dir["data/*.yaml"].size).to eq 1
    end

    it "re-fetches an existing record when refresh is set" do
      stub_pages
      described_class.run
      described_class.run(refresh: true)
      expect(GbFetcher::Jianbiaoku).to have_received(:get).exactly(4).times
    end

    it "stops at the limit" do
      allow(GbFetcher::Jianbiaoku).to receive(:each_book) do |categories:, &block|
        block.call book("108603", "工业建筑节能设计统一标准", "GB 51245-2017")
        block.call book("56160", "建筑设计防火规范[附条文说明]", "GB 50016-2014（2018年版）")
      end
      stub_pages
      paths = described_class.run(limit: 1)
      expect(paths.size).to eq 1
      expect(Dir["data/*.yaml"].size).to eq 1
    end

    it "skips a book whose pages cannot be built and keeps going" do
      allow(GbFetcher::Jianbiaoku).to receive(:each_book) do |categories:, &block|
        block.call book("999", "BROKEN", "GB 51246-2017")
        block.call book("108603", "工业建筑节能设计统一标准", "GB 51245-2017")
      end
      stub_pages # raises for book 999
      expect { described_class.run }.to output(/Error processing jianbiaoku book 999/).to_stderr
      expect(Dir["data/*.yaml"].map { |p| File.basename(p) }).to eq ["gb-51245-2017.yaml"]
    end
  end
end
