# frozen_string_literal: true

require "relaton/bib"
require "relaton/gb"
require "relaton/gb/gb_scraper"
require "relaton/index"
require "pubid"

# GbFetcher crawls the Chinese national standards catalogue on
# openstd.samr.gov.cn (GB, GB/T and GB/Z) into Relaton YAML files under
# data/ — the machine index the relaton-data-gb Pages site publishes
# (relaton#206 shape: manifest + shards served by the shared data-deploy
# workflow).
#
# All per-page parsing belongs to the gem's GbScraper (Relaton::Gb): this
# fetcher only enumerates the catalogue, fetches each hit's detail page in a
# bounded worker pool, persists what the scraper builds, and indexes each
# document by its Pubid::Gb identifier.
module GbFetcher
  # The published machine index base name: index-v2 is the structured
  # Pubid::Gb index (`Relaton::Gb::INDEXFILE` once the gem carries it).
  INDEXFILE = "index-v2".freeze

  autoload :Http,           "gb_fetcher/http"
  autoload :Catalog,        "gb_fetcher/catalog"
  autoload :Build,          "gb_fetcher/build"
  autoload :YamlStore,      "gb_fetcher/yaml_store"
  autoload :Indexer,        "gb_fetcher/indexer"
  autoload :Mohurd,         "gb_fetcher/mohurd"
  autoload :Ebook,          "gb_fetcher/ebook"
  autoload :Official,       "gb_fetcher/official"
  autoload :OfficialBuild,  "gb_fetcher/official_build"
end
