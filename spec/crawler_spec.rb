# frozen_string_literal: true

RSpec.describe "crawler.rb" do
  around do |example|
    Dir.mktmpdir do |dir|
      Dir.chdir(dir) { example.run }
    end
  end

  before do
    FileUtils.mkdir_p "data"
    File.write "data/gb-stale.yaml", "stale"
    %w[index-v2.yaml index-v2.zip index-v1.yaml].each { |f| File.write f, "old" }
    # A source file next to the indexes: a bare `index*` glob deletes it
    # (the relaton-data-bipm bug).
    File.write "index_builder.rb", "# source"
    allow(GbFetcher::Build).to receive(:run)
  end

  def run_crawler
    load File.join(ROOT, "crawler.rb")
  end

  it "crawls the GB catalogue in prune mode" do
    run_crawler
    expect(GbFetcher::Build).to have_received(:run).with(prune: true)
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
