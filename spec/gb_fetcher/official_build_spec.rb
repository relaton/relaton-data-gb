# frozen_string_literal: true

require "relaton/gb"

RSpec.describe GbFetcher::OfficialBuild do
  def record(code, printed: code, title: "工业建筑节能设计统一标准",
             published: "2017-05-27", implemented: "2018-01-01", abolished: nil,
             status: "activated", source: "https://www.mohurd.gov.cn/notice")
    GbFetcher::Official::Record.new(
      docid: ::Pubid::Gb::Identifier.parse(code), printed: printed, title: title,
      published: published, implemented: implemented, abolished: abolished,
      status: status,
      publisher: GbFetcher::Official::PUBLISHERS[:mohurd], source: source,
    )
  end

  describe ".run" do
    around do |example|
      Dir.mktmpdir { |dir| Dir.chdir(dir) { example.run } }
    end

    before do
      Relaton::Index.reset_pool!
      allow(GbFetcher::Official).to receive(:records)
        .and_return([record("GB 51245-2017")])
    end

    after { Relaton::Index.reset_pool! }

    it "writes the record and keys index-v2 by Pubid::Gb" do
      paths = described_class.run

      expect(paths.map { |p| File.basename(p) }).to eq ["gb-51245-2017.yaml"]
      yaml = File.read("data/gb-51245-2017.yaml", encoding: "UTF-8")
      expect(yaml).not_to include "fetched:"
      expect(yaml).to include "content: GB 51245-2017"
      expect(yaml).to include "工业建筑节能设计统一标准"
      expect(yaml).to include "type: published"
      expect(yaml).to include "type: implemented"
      expect(yaml).to include "topic: engineering-and-construction"
      expect(yaml).to include "content: activated"
      expect(Relaton::Gb::Item.from_yaml(yaml).to_yaml).to eq yaml

      rows = YAML.safe_load(File.read("index-v2.yaml"), permitted_classes: [Symbol])
      expect(rows.size).to eq 1
      expect(rows.first[:file]).to eq "data/gb-51245-2017.yaml"
      expect(rows.first[:id]).to include("_type" => "pubid:gb:standard", "publisher" => "GB",
                                         "number" => "51245", "year" => "2017")
    end

    it "writes an edition's printed designation as a secondary identifier" do
      allow(GbFetcher::Official).to receive(:records)
        .and_return([record("GB 50016-2014", printed: "GB 50016-2014（2018年版）", title: "建筑设计防火规范")])

      described_class.run

      yaml = File.read("data/gb-50016-2014.yaml", encoding: "UTF-8")
      item = Relaton::Gb::Item.from_yaml(yaml)
      expect(item.docidentifier.map(&:content)).to eq ["GB 50016-2014", "GB 50016-2014（2018年版）"]
    end

    it "stops at the limit" do
      allow(GbFetcher::Official).to receive(:records)
        .and_return([record("GB 51245-2017"), record("GB 50016-2014", title: "建筑设计防火规范")])

      paths = described_class.run(limit: 1)

      expect(paths.size).to eq 1
      expect(Dir["data/*.yaml"].size).to eq 1
    end

    it "leaves an unchanged record byte-identical" do
      described_class.run
      first = File.read("data/gb-51245-2017.yaml", encoding: "UTF-8")
      described_class.run

      expect(File.read("data/gb-51245-2017.yaml", encoding: "UTF-8")).to eq first
      expect(Dir["data/*.yaml"].size).to eq 1
    end
  end
end
