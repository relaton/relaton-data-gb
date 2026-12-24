# frozen_string_literal: true

RSpec.describe GbFetcher::Catalog do
  let(:html) do
    File.read(File.expand_path("../fixtures/std_list.html", __dir__), encoding: "UTF-8")
  end

  describe ".page_url" do
    it "addresses the std_list page by type and page" do
      url = described_class.page_url(2, 3)
      expect(url).to include "openstd.samr.gov.cn/bzgk/std/std_list"
      expect(url).to include "page=3"
      expect(url).to include "pageSize=200"
      expect(url).to include "p.p1=2"
    end
  end

  describe ".page_count" do
    it "reads the page count from the listing's own script" do
      expect(described_class.page_count("var pageSize = 200; var count = 315;"))
        .to eq 315
    end

    it "returns nil when the count is absent" do
      expect(described_class.page_count("<html></html>")).to be_nil
    end
  end

  describe ".parse_hits" do
    it "reads code, hcno, status and release date from each result row" do
      hits = described_class.parse_hits(html)
      expect(hits.map(&:docref)).to eq ["GB/Z 316-2026", "GB/Z 20539-2006"]
      expect(hits.map(&:pid)).to eq %w[
        1B7705ABBFD196DB31890DFD7674ECE2
        A9E8A22D2ACFA1CA2F0B6B0FDD159FD8
      ]
      expect(hits.map(&:status)).to eq ["现行", "废止"]
      expect(hits.first.release_date).to eq Date.new(2026, 11, 30)
      expect(hits.first.scraper).to eq Relaton::Gb::GbScraper
    end

    it "returns an empty list for a listing with no result table" do
      expect(described_class.parse_hits("<html><body></body></html>")).to eq []
    end
  end

  describe ".each_page" do
    it "walks pages until the page count is reached" do
      allow(GbFetcher::Http).to receive(:get).and_return(html)
      pages = []
      described_class.each_page(types: [3]) do |type, page, total, hits|
        pages << [type, page, total, hits.size]
      end
      expect(pages).to eq [[3, 1, 2, 2], [3, 2, 2, 2]]
    end
  end
end
