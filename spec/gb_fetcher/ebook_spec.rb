# frozen_string_literal: true

RSpec.describe GbFetcher::Ebook do
  fixtures = File.expand_path("../fixtures", __dir__)
  let(:search_page) { File.read(File.join(fixtures, "ebook_search_gb50016.html"), encoding: "UTF-8") }

  describe ".search_url" do
    it "searches the 编号 field page by page" do
      url = described_class.search_url("GB5", 2)

      expect(url).to start_with "https://ebook.chinabuilding.com.cn/zbooklib/search?"
      expect(url).to include "SearchKey=GB5"
      expect(url).to include "fieldType=Bookcode"
      expect(url).to include "PageIndex=2"
    end
  end

  describe ".total_of" do
    it "reads the result count" do
      expect(described_class.total_of(search_page)).to eq 48
    end
  end

  describe ".parse_page" do
    it "reads every result card's code, title, status, dates and detail url" do
      entries = described_class.parse_page(search_page)

      expect(entries.size).to eq 20
      current = entries.find { |entry| entry.code == "GB50016-2014(2018年版)" }
      expect(current.title).to eq "建筑设计防火规范(2018年版)"
      expect(current.status).to eq "现行"
      expect(current.published).to eq "2018-03-30"
      expect(current.implemented).to eq "2018-10-01"
      expect(current.abolished).to be_nil
      expect(current.url)
        .to eq "https://ebook.chinabuilding.com.cn/zbooklib/book/detail/show?SiteID=1&bookID=104559"
    end

    it "reads a superseded edition's status and abolishment date" do
      entries = described_class.parse_page(search_page)
      old = entries.find { |entry| entry.code == "GB50016-2014" }

      expect(old.status).to eq "废止"
      expect(old.abolished).to eq "2018-10-01"
    end
  end

  describe ".each_entry" do
    it "walks every page of each query" do
      page_path = "#{described_class::SEARCH_URL}?"
      requested = []
      allow(GbFetcher::Http).to receive(:get) do |url|
        requested << url
        if url.include?("SearchKey=GB%2FT5") || url.include?("SearchKey=GB/T5")
          '<html><body><span class="pageTotal">共0 条结果</span></body></html>'
        else
          search_page.sub("共48 条结果", "共40 条结果")
        end
      end

      entries = described_class.each_entry(workers: 1).to_a

      expect(requested).to include a_string_including("SearchKey=GB5", "PageIndex=1")
      expect(requested).to include a_string_including("SearchKey=GB5", "PageIndex=2")
      expect(requested.any? { |u| u.start_with?(page_path) }).to be true
      expect(entries.size).to eq 40
    end
  end
end
