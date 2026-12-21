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
      labels_by_record = @namer.custom_names.transform_values(&:to_s)
      extracted_tables = []

      tables.each do |table_name|
        table_klass = @models_by_table.fetch(table_name)
        rows = extract_rows(table_name, table_klass)
        next if rows.empty? && !write_empty_files

        primary_key = table_klass&.primary_key || "id"
        pk_columns = Array(primary_key)
        labeled_rows = rows.each_with_object({}) do |record, hash|
          label = record_name(record, table_name, primary_key)
          if label == "_fixture"
            raise ArgumentError, "Fixture table #{table_name} contains reserved record label _fixture"
          end

          if pk_columns.all? { |column| record.key?(column) && !record[column].nil? }
            pk_values = pk_columns.map { |column| record[column].to_s }
            labels_by_record[[table_name, pk_values]] = label
          end

          hash[label] = record
        end

        extracted_tables << [table_name, table_klass, labeled_rows]
      end

      fixtures = extracted_tables.map do |table_name, table_klass, labeled_rows|
        fixture_data = if identify_by_label && table_klass
          labeled_rows.transform_values do |record|
            apply_identify_by_label(record, table_klass, labels_by_record)
          end
        else
          labeled_rows
        end
        fixture_data = {"_fixture" => {"model_class" => table_klass.name}}.merge(fixture_data) if table_klass

        write_fixture_file fixture_data, table_name

        File.basename(fixture_file(table_name))
      end

      say "Built #{fixtures.to_sentence}"
      fixtures
    end

    private

    def extract_rows(table_name, table_klass)
      generated_names = generated_column_names(table_name)
      if table_klass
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
    end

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

    def apply_identify_by_label(record, table_klass, labels_by_record)
      record = record.dup
      primary_key = table_klass.primary_key
      pk_columns = Array(primary_key)
      record.delete(primary_key) if primary_key && !table_klass.composite_primary_key?

      reflection_klass = sti_reflection_class(record, table_klass)
      reflection_klass.reflect_on_all_associations(:belongs_to).each do |reflection|
        next if reflection.foreign_key.is_a?(Array)

        fk_column = reflection.foreign_key.to_s
        association_name = reflection.name.to_s
        next if association_name == fk_column
        next if pk_columns.include?(fk_column)
        next unless record.key?(fk_column)

        fk_value = record[fk_column]
        next if fk_value.nil?

        if reflection.polymorphic?
          rewrite_polymorphic_belongs_to(record, reflection, fk_column, fk_value, labels_by_record)
        else
          rewrite_belongs_to(record, reflection, fk_column, fk_value, labels_by_record)
        end
      end

      record
    end

    def sti_reflection_class(record, table_klass)
      sti_type = record[table_klass.inheritance_column]
      return table_klass if sti_type.blank?

      sti_klass = sti_type.safe_constantize
      (sti_klass && sti_klass < ActiveRecord::Base) ? sti_klass : table_klass
    end

    def rewrite_polymorphic_belongs_to(record, reflection, fk_column, fk_value, labels_by_record)
      type_column = reflection.foreign_type.to_s
      polymorphic_type = record[type_column]
      return if polymorphic_type.blank?

      target_klass = polymorphic_type.safe_constantize
      return unless target_klass && target_klass < ActiveRecord::Base
      return if target_klass.composite_primary_key?
      if reflection.options[:primary_key] &&
          reflection.options[:primary_key].to_s != target_klass.primary_key.to_s
        return
      end

      referenced_label = labels_by_record[[target_klass.table_name, [fk_value.to_s]]]
      return unless referenced_label

      record.delete(fk_column)
      record.delete(type_column)
      record[reflection.name.to_s] = "#{referenced_label} (#{polymorphic_type})"
    end

    def rewrite_belongs_to(record, reflection, fk_column, fk_value, labels_by_record)
      target_klass = reflection.klass
      return if target_klass.composite_primary_key?
      return unless reflection.association_primary_key.to_s == target_klass.primary_key.to_s

      referenced_label = labels_by_record[[target_klass.table_name, [fk_value.to_s]]]
      return unless referenced_label

      record.delete(fk_column)
      record[reflection.name.to_s] = referenced_label
    rescue NameError
      nil
    end
  end
end
