# frozen_string_literal: true

require "fixture_builder/model_resolver"

module FixtureBuilder
  class Builder
    include Delegations::Namer
    include Delegations::Configuration

    def initialize(configuration, namer, builder_block, legacy_marker_migration: false)
      @configuration = configuration
      @namer = namer
      @builder_block = builder_block
      @legacy_marker_migration = legacy_marker_migration
    end

    def generate!
      say "Building fixtures"
      clean_out_old_data
      create_fixture_objects
      names_from_ivars!
      @models_by_table = resolve_models_by_table
      write_data_to_files
      after_build&.call
    end

    protected

    def create_fixture_objects
      load_legacy_fixtures if legacy_fixtures.present?
      surface_errors { instance_eval(&@builder_block) }
    end

    def load_legacy_fixtures
      legacy_fixtures.each do |fixture_file|
        fixture_sets = ActiveRecord::FixtureSet.create_fixtures(
          File.dirname(fixture_file),
          File.basename(fixture_file, ".*")
        )
        populate_custom_names(fixture_sets)
      end
    end

    # standard:disable Rails/Exit, Rails/Output
    def surface_errors
      yield
    rescue Object => e
      puts
      say "There was an error building fixtures", e.inspect
      puts
      puts e.backtrace
      puts
      exit!
    end
    # standard:enable Rails/Exit, Rails/Output

    def names_from_ivars!
      instance_values.each do |var, value|
        name(var, value) if value.is_a? ActiveRecord::Base
      end
    end

    def write_data_to_files
      remove_stale_fixture_files(dump_tables)
    end

    def clean_out_old_data
      delete_tables
    end

    def delete_tables
      ActiveRecord::Base.connection.disable_referential_integrity do
        tables.each do |t|
          ActiveRecord::Base.connection.delete(format(delete_sql,
            table: ActiveRecord::Base.connection.quote_table_name(t)))
        end
      end
    end

    # standard:disable Rails/Output
    def say(*messages)
      puts messages.map { |message| "=> #{message}" }
    end
    # standard:enable Rails/Output

    def dump_tables
      fixtures = tables.inject([]) do |files, table_name|
        table_klass = @models_by_table.fetch(table_name)
        generated_names = generated_column_names(table_name)
        rows = if table_klass
          table_klass.unscoped do
            table_klass.order(Array(table_klass.primary_key)).all.collect do |obj|
              attrs = obj.attributes_before_type_cast.slice(*table_klass.column_names)
              attrs.each do |attr_name, value|
                column_type = table_klass.columns_hash.fetch(attr_name).type
                next unless %i[json jsonb].include?(column_type) && value.is_a?(String)

                attrs[attr_name] = JSON.parse(value)
              end
              attrs.except(*generated_names)
            end
          end
        else
          ActiveRecord::Base.connection.select_all(format(select_sql,
            table: ActiveRecord::Base.connection.quote_table_name(table_name)))
            .map { |row| row.except(*generated_names) }
        end
        next files if rows.empty? && !write_empty_files

        fixture_data = rows.inject({}) do |hash, record|
          label = record_name(record, table_name, table_klass&.primary_key || "id")
          if label == "_fixture"
            raise ArgumentError, "Fixture table #{table_name} contains reserved record label _fixture"
          end

          record = apply_identify_by_label(record, table_klass) if identify_by_label
          hash.merge(label => record)
        end
        fixture_data = {"_fixture" => {"model_class" => table_klass.name}}.merge(fixture_data) if table_klass

        write_fixture_file fixture_data, table_name

        files + [File.basename(fixture_file(table_name))]
      end
      say "Built #{fixtures.to_sentence}"
      fixtures
    end

    private

    def resolve_models_by_table
      resolver = ModelResolver.new(
        connection_pool: ActiveRecord::Base.connection_pool,
        model_classes: model_classes,
        prefer_conventional_models: prefer_conventional_models
      )
      tables.each_with_object({}) do |table_name, models_by_table|
        models_by_table[table_name] = resolver.resolve(table_name)
      end
    end

    # A database-generated (virtual/stored generated) column cannot be
    # inserted, so Rails rejects a fixture file containing it. Only those
    # column names are removed from the extracted rows; everything else a row
    # carries - including an expression a custom `select_sql` selects - is
    # left as it was produced.
    def generated_column_names(table_name)
      connection = ActiveRecord::Base.connection
      return [] unless connection.supports_virtual_columns?

      connection.columns(table_name).select(&:virtual?).map(&:name)
    end

    def write_fixture_file(fixture_data, table_name)
      FixtureFile.new(fixture_file(table_name)).write(
        fixture_data.to_yaml,
        suppress_unmarked_warning: @legacy_marker_migration
      )
    end

    def remove_stale_fixture_files(emitted_files)
      Dir.glob(fixtures_dir("*.yml")).each do |path|
        FixtureFile.new(path).delete_if_generated unless emitted_files.include?(File.basename(path))
      end
    end

    def fixture_file(table_name)
      fixtures_dir("#{table_name}.yml")
    end

    def apply_identify_by_label(record, table_klass)
      record = record.dup
      primary_key = table_klass&.primary_key || "id"
      Array(primary_key).each { |column| record.delete(column) }

      record.keys.each do |column_name|
        next unless column_name.end_with?("_id")
        next if identify_by_label_excluded_column_names.include?(column_name)

        value = record[column_name]
        next if value.nil?

        referenced_label = @namer.custom_name_for_id(value)
        next unless referenced_label

        association_name = column_name.delete_suffix("_id")
        type_column_name = "#{association_name}_type"
        polymorphic_type = record[type_column_name]

        record.delete(column_name)
        if polymorphic_type.present?
          record.delete(type_column_name)
          record[association_name] = "#{referenced_label} (#{polymorphic_type})"
        else
          record[association_name] = referenced_label
        end
      end

      record
    end
  end
end
