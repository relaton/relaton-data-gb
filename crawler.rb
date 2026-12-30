# frozen_string_literal: true

# Crawler entry point. relaton/support's shared crawler.yml runs
# `bundle exec ruby crawler.rb`, then zips every changed index*.yaml and
# commits data/ with the yaml and zip. Nothing is zipped here.
#
# Walks the openstd.samr.gov.cn national standards catalogue: GB (p.p1=1),
# GB/T (p.p1=2) and GB/Z (p.p1=3), fetches each detail page through the
# gem's GbScraper, and writes data/*.yaml and index-v2.yaml.

require "fileutils"
$LOAD_PATH.unshift File.expand_path("lib", __dir__)
require "gb_fetcher"

# Narrower than `index*`, which would also match a Ruby source named index*.rb
# next to this file -- relaton-data-bipm hit that bug. spec/crawler_spec.rb
# guards it.
FileUtils.rm Dir.glob("index-v*.{yaml,zip}")

# Optional partial-crawl args (the crawler workflow's `args` input):
#   --types=1,2,3   restrict to catalogue p.p1 filter values
#   --limit=N       stop after N documents
#   --workers=N     concurrent detail fetches
#   --page-workers=N concurrent listing-page fetches
options = {}
ARGV.each do |arg|
  case arg
  when /\A--types=([\d,]+)\z/ then options[:types] = Regexp.last_match(1).split(",").map(&:to_i)
  when /\A--limit=(\d+)\z/ then options[:limit] = Regexp.last_match(1).to_i
  when /\A--workers=(\d+)\z/ then options[:workers] = Regexp.last_match(1).to_i
  when /\A--page-workers=(\d+)\z/ then options[:page_workers] = Regexp.last_match(1).to_i
  end
end

# data/ is kept, not removed: `prune: true` deletes the files this run did not
# write (withdrawn documents), but only when the run wrote at least 90% of the
# existing corpus. A crawl that stops early therefore leaves data/ as it was,
# where an `rm -rf data` would commit and publish a mass deletion.
index = GbFetcher::Indexer.new
# The daily full crawl also builds the engineering-construction national
# standards (GB 5xxxx, which openstd.samr.gov.cn excludes) from the official
# sources — 住房和城乡建设部 标准公告 and 国标电子书库 — and keeps those records
# from the openstd prune. A partial crawl (--types/--limit) walks openstd only.
partial = options.key?(:types) || options.key?(:limit)
keep = partial ? [] : GbFetcher::OfficialBuild.run(index: index)
GbFetcher::Build.run(prune: true, index: index, keep: keep, **options)
