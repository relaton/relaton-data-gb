# frozen_string_literal: true

require "relaton/gb"

# A scraper stand-in for Build specs: returns the ItemData of the recorded
# GB/T 5606.1-2004 page for its hit. It stands in for Relaton::Gb::GbScraper
# only so the spec never touches openstd.samr.gov.cn.
module GbFetcherSpec
  module FixtureScraper
    FIXTURE = File.expand_path("../fixtures/data/gb-t-5606-1-2004.yaml", __dir__)

    def self.scrape_doc(_hit)
      Relaton::Gb::Item.from_yaml(File.read(FIXTURE, encoding: "UTF-8"))
    end
  end
end

RSpec.describe GbFetcher::Build do
  let(:fixture) do
    File.read(File.expand_path("../fixtures/data/gb-t-5606-1-2004.yaml", __dir__),
              encoding: "UTF-8")
  end

  describe ".slug" do
    it "normalizes a GB code into a file-safe slug" do
      expect(described_class.slug("GB/T 5606.1-2004")).to eq "gb-t-5606-1-2004"
      expect(described_class.slug("GB 2024-2016")).to eq "gb-2024-2016"
      expect(described_class.slug("GB/Z 316-2026")).to eq "gb-z-316-2026"
    end
  end

  describe ".dedupe" do
    it "keeps the first hit of each code" do
      a = Relaton::Gb::Hit.new(pid: "A", docref: "GB/T 1.1-2020", scraper: nil)
      b = Relaton::Gb::Hit.new(pid: "B", docref: "GB/T 1.1-2020", scraper: nil)
      c = Relaton::Gb::Hit.new(pid: "C", docref: "GB/T 1.2-2020", scraper: nil)
      expect(described_class.dedupe([a, b, c], {})).to eq [a, c]
    end
  end

  describe ".normalize_ccs" do
    def item_with_ccs(code)
      item = Relaton::Gb::Item.from_yaml(fixture)
      ccs = item.ext.ccs.first
      ccs.text = nil
      ccs.code = code
      item
    end

    it "upper-cases a lower-case CCS code" do
      item = item_with_ccs("x87")
      described_class.normalize_ccs(item)
      expect(item.ext.ccs.map(&:code)).to eq ["X87"]
    end

    it "drops a CCS code the cnccs reference data cannot resolve" do
      item = item_with_ccs("Z99")
      described_class.normalize_ccs(item)
      expect(item.ext.ccs).to be_empty
    end

    it "drops a blank CCS code so the record round-trips" do
      item = item_with_ccs("")
      described_class.normalize_ccs(item)
      expect(item.ext.ccs).to be_empty
      expect(item.to_yaml).not_to include("ccs:")
    end
  end

  describe ".normalize_ics" do
    it "drops an ICS entry with a blank code so the record round-trips" do
      item = Relaton::Gb::Item.from_yaml(fixture)
      item.ext.ics = [Relaton::Bib::ICS.new(code: "")]
      described_class.normalize_ics(item)
      expect(item.ext.ics).to be_empty
      expect(item.to_yaml).not_to include("ics:")
    end
  end

  describe ".prune_stale" do
    around do |example|
      Dir.mktmpdir { |dir| Dir.chdir(dir) { example.run } }
    end

    it "deletes a file the run did not write when the run wrote most of the corpus" do
      store = GbFetcher::YamlStore.new("data")
      written = (1..9).map { |i| store.write("gb-#{i}", "---\nid: GB#{i}\n") }
      store.write("gb-stale", "---\nid: GBstale\n")
      deleted = described_class.prune_stale(store, written)
      expect(deleted.map { |f| File.basename(f) }).to eq ["gb-stale.yaml"]
      expect(store.exist?("gb-stale")).to be false
    end

    it "deletes nothing when the run wrote less than 90% of the corpus" do
      store = GbFetcher::YamlStore.new("data")
      written = (1..2).map { |i| store.write("gb-#{i}", "---\nid: GB#{i}\n") }
      (3..10).each { |i| store.write("gb-#{i}", "---\nid: GB#{i}\n") }
      expect(described_class.prune_stale(store, written)).to eq []
      expect(store.files.size).to eq 10
    end
  end

  describe ".run" do
    around do |example|
      Dir.mktmpdir { |dir| Dir.chdir(dir) { example.run } }
    end

    before { Relaton::Index.reset_pool! }
    after { Relaton::Index.reset_pool! }

    let(:hit) do
      Relaton::Gb::Hit.new(
        pid: "B32027E7AEF4CB6D1515A02985FC5B40",
        docref: "GB/T 5606.1-2004",
        scraper: GbFetcherSpec::FixtureScraper,
      )
    end

    it "writes the YAML (without a fetch date) and keys index-v2 by Pubid::Gb" do
      allow(GbFetcher::Catalog).to receive(:each_page) do |types:, workers:, &block|
        block.call(2, 1, 1, [hit])
      end

      count = described_class.run(workers: 1)

      expect(count).to eq 1
      yaml = File.read("data/gb-t-5606-1-2004.yaml", encoding: "UTF-8")
      expect(yaml).to eq fixture
      expect(yaml).not_to include "fetched:"

      rows = YAML.safe_load(File.read("index-v2.yaml"), permitted_classes: [Symbol])
      expect(rows.size).to eq 1
      expect(rows.first[:file]).to eq "data/gb-t-5606-1-2004.yaml"
      expect(rows.first[:id]).to include("_type" => "pubid:gb:standard",
                                        "publisher" => "GB",
                                        "mandate" => "T",
                                        "number" => "5606",
                                        "part" => "1",
                                        "year" => "2004")
    end

    it "stops at the limit" do
      other = Relaton::Gb::Hit.new(
        pid: "B32027E7AEF4CB6D1515A02985FC5B41",
        docref: "GB/T 5606.2-2004",
        scraper: GbFetcherSpec::FixtureScraper,
      )
      allow(GbFetcher::Catalog).to receive(:each_page) do |types:, workers:, &block|
        block.call(2, 1, 1, [hit, other])
      end
      expect(described_class.run(workers: 1, limit: 1)).to eq 1
      expect(Dir["data/*.yaml"].size).to eq 1
    end
  end
end
