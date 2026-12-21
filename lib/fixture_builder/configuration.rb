# frozen_string_literal: true

require "active_support"
require "active_support/core_ext"
require "digest"
require "fileutils"
require "hashdiff"
require "tempfile"
require "fixture_builder/generation_lock"
require "fixture_builder/source_snapshot"

module FixtureBuilder
  class Configuration
    include Delegations::Namer

    MANIFEST_VERSION = 1

    ACCESSIBLE_ATTRIBUTES = %i[select_sql delete_sql skip_tables files_to_check record_name_fields
      fixture_builder_file fixture_directory after_build legacy_fixtures model_name_procs
      write_empty_files model_classes prefer_conventional_models
      identify_by_label identify_by_label_excluded_column_names].freeze
    attr_accessor :after_build, :legacy_fixtures, :model_name_procs, :write_empty_files,
      :prefer_conventional_models, :identify_by_label
    attr_reader :model_classes, :identify_by_label_excluded_column_names
    attr_writer :files_to_check, :skip_tables, :record_name_fields, :fixture_builder_file, :fixture_directory

    SCHEMA_FILES = ["db/schema.rb", "db/development_structure.sql", "db/test_structure.sql",
      "db/production_structure.sql"].freeze

    def initialize(options = {})
      @namer = Namer.new(self)
      self.use_sha1_digests = options[:use_sha1_digests] if options.key?(:use_sha1_digests)
      @write_empty_files = true
      @model_classes = {}
      @prefer_conventional_models = false
      @identify_by_label = false
      @identify_by_label_excluded_column_names = []
    end

    def identify_by_label_excluded_column_names=(column_names)
      @identify_by_label_excluded_column_names = Array(column_names).map(&:to_s)
    end

    # Maps table names to the model each table's fixtures use, by class or class
    # name, overriding model discovery for those tables.
    def model_classes=(mapping)
      @model_classes = mapping.to_h.transform_keys(&:to_s)
    end

    def include(*args)
      class_eval do
        args.each do |arg|
          include arg
        end
      end
    end

    # @api private Requires the given configuration files, which configure the
    # shared configuration, storing their factories instead of running them.
    # Factory calls build immediately again once the files are loaded, even if
    # one raises. Used by FixtureBuilder.load_configuration.
    def load_factories(files)
      @factories = []
      files.each { |file| require(file) }
      @loaded_factories = @factories
    ensure
      @factories = nil
    end

    # @api private Builds fixtures from the factories loaded by load_factories,
    # running each through the usual up-to-date check.
    def build
      factories = @loaded_factories.to_a
      @loaded_factories = nil
      factories.each { |block| factory(&block) }
    end

    # @api private Removes the manifest and the marked YAML files in both the
    # configured fixture directory and the Rails fixture directory. Unmarked
    # files are kept.
    def clean
      FileUtils.rm_f(fixture_builder_file)
      directories = [FixturesPath.absolute_rails_fixtures_path, fixture_directory]
      patterns = directories.map { |directory| File.join(File.expand_path(directory.to_s), "*.yml") }.uniq
      Dir.glob(patterns).each { |path| FixtureFile.new(path).delete_if_generated }
    end

    def factory(&block)
      return @factories << block if @factories

      return unless rebuild_fixtures_preflight?

      generation_lock = GenerationLock.new(
        manifest_lock_path: lock_path,
        fixture_directory: fixture_directory
      )
      generation_lock.synchronize do
        snapshot = source_snapshot
        next unless rebuild_fixtures?(snapshot)

        legacy_marker_migration = legacy_marker_manifest_on_disk?
        invalidate_config
        @builder = Builder.new(
          self,
          @namer,
          block,
          legacy_marker_migration: legacy_marker_migration
        ).generate!
        write_config(snapshot)
      end
    end

    def select_sql
      @select_sql ||= "SELECT * FROM %<table>s"
    end

    def select_sql=(sql)
      if sql.include?("%s")
        raise ArgumentError,
          "Positional %s table placeholders are no longer supported; use %<table>s or %{table}. " \
            "See https://docs.ruby-lang.org/en/3.3/format_specifications_rdoc.html" \
            "#label-Reference+by+Name."
      end

      FixtureBuilder.deprecator.warn(
        "select_sql= is deprecated and planned for removal in FixtureBuilder 0.7. " \
          "If you are actively using this feature, please share your use case at " \
          "https://github.com/rdy/fixture_builder/issues/94 so we can consider the best way " \
          "to continue to support it.",
        caller_locations
      )
      @select_sql = sql
    end

    def delete_sql
      @delete_sql ||= "DELETE FROM %<table>s"
    end

    def delete_sql=(sql)
      if sql.include?("%s")
        raise ArgumentError,
          "Positional %s table placeholders are no longer supported; use %<table>s or %{table}. " \
            "See https://docs.ruby-lang.org/en/3.3/format_specifications_rdoc.html" \
            "#label-Reference+by+Name."
      end

      FixtureBuilder.deprecator.warn(
        "delete_sql= is deprecated and planned for removal in FixtureBuilder 0.7. " \
          "If you are actively using this feature, please share your use case at " \
          "https://github.com/rdy/fixture_builder/issues/94 so we can consider the best way " \
          "to continue to support it.",
        caller_locations
      )
      @delete_sql = sql
    end

    def skip_tables
      @skip_tables ||= %w[schema_migrations ar_internal_metadata]
    end

    def files_to_check
      @files_to_check ||= schema_definition_files
    end

    def schema_definition_files
      Dir["db/*"].select { |file| SCHEMA_FILES.include?(file) }
    end

    # A portable digest of fixture inputs; independent of any generated output.
    def cache_key = source_snapshot.cache_key

    def record_name_fields
      @record_name_fields ||= %w[unique_name display_name name title username login]
    end

    def use_sha1_digests = @use_sha1_digests || false

    def use_sha1_digests=(value)
      FixtureBuilder.deprecator.warn(
        "use_sha1_digests is deprecated and will be removed in FixtureBuilder 0.7; " \
          "it is ignored because SHA-256 is always used",
        caller_locations
      )
      @use_sha1_digests = value
    end

    def fixture_builder_file
      @fixture_builder_file ||= ::Rails.root.join("tmp/fixture_builder.yml")
    end

    def lock_path
      "#{File.expand_path(fixture_builder_file.to_s)}.lock"
    end

    def name_model_with(model_class, &block)
      @namer.name_model_with(model_class, &block)
    end

    def tables
      ActiveRecord::Base.connection.tables - skip_tables
    end

    def fixture_directory
      @fixture_directory ||= FixturesPath.absolute_rails_fixtures_path
    end

    def fixtures_dir(path = "")
      File.expand_path(File.join(fixture_directory, path))
    end

    private

    def source_snapshot
      files = files_to_check + legacy_fixtures.to_a + FixtureBuilder.configuration_files
      SourceSnapshot.new(files, root: FixtureBuilder.application_root)
    end

    # Digests only marked YAML, so hand-written fixtures beside generated ones
    # do not make the output look stale.
    def fixture_hashes
      pattern = File.join(fixture_directory.to_s, "*.yml")
      generated = Dir.glob(pattern).sort.select { |filename| FixtureFile.new(filename).generated? }
      generated.each_with_object({}) do |filename, hash|
        hash[File.basename(filename)] = file_digest(filename)
      end
    end

    def file_digest(filename)
      Digest::SHA256.file(filename.to_s).hexdigest
    end

    def read_config
      YAML.safe_load_file(fixture_builder_file)
    end

    def rebuild_fixtures_preflight?
      rebuild_fixtures?(source_snapshot, announce: false)
    rescue Errno::ENOENT
      true
    end

    def current_manifest?(manifest)
      required_keys = %w[fixtures sources version]
      allowed_keys = required_keys + %w[generated_file_marker cache_key]
      manifest.is_a?(Hash) &&
        (manifest.keys - allowed_keys).empty? &&
        required_keys.all? { |key| manifest.key?(key) } &&
        (!manifest.key?("generated_file_marker") || manifest["generated_file_marker"] == true) &&
        (!manifest.key?("cache_key") || manifest["generated_file_marker"] == true) &&
        manifest["version"] == MANIFEST_VERSION &&
        digest_hash?(manifest["sources"]) && digest_hash?(manifest["fixtures"])
    end

    def legacy_marker_manifest?(manifest)
      current_manifest?(manifest) && !manifest.key?("generated_file_marker")
    end

    def legacy_marker_manifest_on_disk?
      legacy_marker_manifest?(read_config)
    rescue Errno::ENOENT
      false
    end

    def digest_hash?(hash)
      hash.is_a?(Hash) && hash.all? do |key, digest|
        key.is_a?(String) && digest.is_a?(String)
      end
    end

    def invalidate_config
      FileUtils.rm(fixture_builder_file) if File.exist?(fixture_builder_file)
    end

    def write_config(snapshot)
      manifest = {
        "version" => MANIFEST_VERSION,
        "sources" => snapshot.sources,
        "cache_key" => snapshot.cache_key,
        "fixtures" => fixture_hashes,
        "generated_file_marker" => true
      }
      destination = fixture_builder_file.to_s
      directory = File.dirname(destination)
      FileUtils.mkdir_p(directory)
      Tempfile.create(["fixture_builder", ".yml"], directory) do |file|
        temporary_path = file.path
        file.write(YAML.dump(manifest))
        file.flush
        file.fsync
        file.close
        File.rename(temporary_path, destination)
      end
    end

    # standard:disable Rails/Output
    def rebuild_fixtures?(snapshot, announce: true)
      unless ::File.exist?(fixture_builder_file)
        if announce
          puts "=> rebuilding fixtures because fixture_builder config file #{fixture_builder_file} does not exist"
        end
        return true
      end

      manifest = read_config
      unless current_manifest?(manifest)
        if announce
          puts "=> rebuilding fixtures because fixture_builder config file #{fixture_builder_file} has an invalid current manifest shape"
        end
        return true
      end

      if legacy_marker_manifest?(manifest)
        puts "=> rebuilding fixtures to mark generated fixture files" if announce
        return true
      end

      if snapshot.sources != manifest["sources"]
        print_hash_diff("source files have changed", snapshot.sources, manifest["sources"]) if announce
        return true
      elsif snapshot.cache_key != manifest["cache_key"]
        puts "=> rebuilding fixtures because the input cache key has changed" if announce
        return true
      elsif fixture_hashes != manifest["fixtures"]
        if announce
          print_hash_diff("generated fixture output has changed", fixture_hashes, manifest["fixtures"])
        end
        return true
      end
      false
    end

    def print_hash_diff(reason, hashes_from_disk, hashes_from_config)
      puts "=> rebuilding fixtures because #{reason} (see http://www.rubydoc.info/gems/hashdiff for diff syntax):"
      Hashdiff.diff(hashes_from_disk, hashes_from_config).each do |diff|
        print "   "
        p diff
      end
    end
    # standard:enable Rails/Output
  end
end
