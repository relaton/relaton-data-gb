# frozen_string_literal: true

require "fileutils"

module GbFetcher
  # Single place that owns YAML I/O for the data/ directory: encoding,
  # location resolution, idempotency policy.
  class YamlStore
    # @return [String] the data directory as given (e.g. "data")
    attr_reader :dir

    def initialize(dir)
      @dir = dir.to_s
      @root = File.expand_path(dir)
      FileUtils.mkdir_p(@root)
    end

    # Write one document. A file whose bytes already equal `yaml` is left
    # untouched (a re-crawl that found nothing new must not churn mtimes);
    # its path is still returned as written.
    #
    # @param name [String] the file base name (no extension)
    # @param yaml [String]
    # @return [String] absolute path written
    def write(name, yaml)
      path = path_for(name)
      return path if File.exist?(path) && File.read(path, encoding: "UTF-8") == yaml

      File.write(path, yaml, encoding: "UTF-8")
      path
    end

    def exist?(name)
      File.exist?(path_for(name))
    end

    # @yieldparam name [String] the file base name
    # @yieldparam path [String] absolute path
    def each_yaml
      return enum_for(:each_yaml) unless block_given?

      Dir[File.join(@root, "*.yaml")].sort.each do |path|
        yield File.basename(path, ".yaml"), path
      end
    end

    # @return [Array<String>] absolute paths of every data file
    def files
      Dir[File.join(@root, "*.yaml")].sort
    end

    def path_for(name)
      name = name.to_s.sub(/\.yaml\z/, "")
      File.join(@root, "#{name}.yaml")
    end

    # The path relative to the repo root, as an index row carries it
    # ("data/<name>.yaml").
    #
    # @param name [String]
    # @return [String]
    def relative_path(name)
      name = name.to_s.sub(/\.yaml\z/, "")
      File.join(File.basename(@root), "#{name}.yaml")
    end
  end
end
