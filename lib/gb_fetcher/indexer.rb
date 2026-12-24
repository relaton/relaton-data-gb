# frozen_string_literal: true

require "relaton/index"
require "pubid"

module GbFetcher
  # Builds the structured index-v2 (Pubid::Gb identifier → data file) over
  # the records a crawl wrote. Mirrors the OMG/nema producers: each document
  # is keyed by its primary docid; a docid pubid cannot read is warned about
  # and left out, not fatal (the data file is already written, and the
  # `relaton index` machine-index build reports what it cannot index).
  class Indexer
    # @param file [String] the index file name in the repo root
    def initialize(file: "#{INDEXFILE}.yaml")
      @index = Relaton::Index.find_or_create(
        :gb, file: file, pubid_class: ::Pubid::Gb::Identifier,
      )
    end

    # @param docid [String] the primary docidentifier (printed form)
    # @param file [String] repo-relative data path (data/x.yaml)
    # @return [Boolean] whether the row was indexed
    def add(docid, file)
      pubid = ::Pubid::Gb::Identifier.parse(docid)
      @index.add_or_update pubid, file
      true
    rescue StandardError => e
      warn "Error indexing `#{docid}` (#{file}): #{e.message}"
      false
    end

    def save
      @index.save
    end
  end
end
