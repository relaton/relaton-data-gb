# frozen_string_literal: true

RSpec.describe "crawler.rb" do
  around do |example|
    Dir.mktmpdir do |dir|
      Dir.chdir(dir) { example.run }
    end
  end

  before do
    @argv = ARGV.dup
    FileUtils.mkdir_p "data"
    File.write "data/gb-stale.yaml", "stale"
    %w[index-v2.yaml index-v2.zip index-v1.yaml].each { |f| File.write f, "old" }
    # A source file next to the indexes: a bare `index*` glob deletes it
    # (the relaton-data-bipm bug).
    File.write "index_builder.rb", "# source"
    allow(GbFetcher::Build).to receive(:run)
    allow(GbFetcher::OfficialBuild).to receive(:run).and_return([])
  end

  after { ARGV.replace @argv }

  def run_crawler
    load File.join(ROOT, "crawler.rb")
  end

  it "crawls the GB catalogue in prune mode, keeping the official GB 5xxxx records" do
    allow(GbFetcher::OfficialBuild).to receive(:run).and_return(["data/gb-51245-2017.yaml"])
    run_crawler
    expect(GbFetcher::OfficialBuild).to have_received(:run).with(index: kind_of(GbFetcher::Indexer))
    expect(GbFetcher::Build).to have_received(:run)
      .with(prune: true, index: kind_of(GbFetcher::Indexer), keep: ["data/gb-51245-2017.yaml"])
  end

  it "leaves the official GB 5xxxx source out of a partial crawl" do
    ARGV.replace(["--limit=5"])
    run_crawler
    expect(GbFetcher::OfficialBuild).not_to have_received(:run)
    expect(GbFetcher::Build).to have_received(:run)
      .with(prune: true, index: kind_of(GbFetcher::Indexer), keep: [], limit: 5)
  end

  it "keeps data/ and removes only the indexes before the crawl" do
    expect(GbFetcher::Build).to receive(:run) do
      expect(File).to exist("data/gb-stale.yaml")
      expect(Dir.glob("index-v*")).to be_empty
    end
    run_crawler
  end

  it "keeps non-index files that start with 'index'" do
    run_crawler
    expect(File).to exist("index_builder.rb")
  end
end
