# frozen_string_literal: true

require "relaton/gb"

module GbFetcher
  # Writes the official engineering-construction national standards
  # (Official: 住房和城乡建设部 标准公告 + 国标电子书库) into data/*.yaml and
  # adds each document to the Pubid::Gb index. The caller keeps the returned
  # paths from the openstd prune.
  module OfficialBuild
    module_function

    # @param store [YamlStore]
    # @param index [Indexer]
    # @param limit [Integer, nil] stop after this many records (partial crawl)
    # @param workers [Integer] concurrent announcement/list fetches
    # @return [Array<String>] absolute paths of every official record
    def run(store: YamlStore.new("data"), index: Indexer.new, limit: nil,
            workers: Official::WORKERS)
      records = Official.records(workers: workers)
      records = records.first(limit) if limit
      written = []
      records.each do |record|
        docref = record.docid.to_s
        slug = Build.slug(docref)
        item = Official.build_item(record)
        item.fetched = nil
        written << store.write(slug, item.to_yaml)
        index.add(docref, store.relative_path(slug))
      end
      index.save
      written
    end
  end
end
