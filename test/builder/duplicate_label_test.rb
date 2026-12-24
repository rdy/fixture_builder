# frozen_string_literal: true

require_relative "../test_helper"

module BuilderTests
  class DuplicateLabelTest < Test::Unit::TestCase
    prepend IsolatedFixtureFilesystem

    with_model :Wizard do
      table do |table|
        table.string :name
      end
    end

    with_model :Enchantment do
      table(id: false) do |table|
        table.string :school, null: false
        table.integer :rank, null: false
        table.string :title
      end

      model do
        self.primary_key = [:school, :rank]
      end
    end

    def test_inferred_names_that_collide_keep_every_record
      generate_for(Wizard.table_name) do
        Wizard.create!(name: "Merlin 1")
        Wizard.create!(name: "Merlin")
      end

      fixture = YAML.safe_load_file(fixture_path("#{Wizard.table_name}.yml"))
      assert_equal "Merlin 1", fixture.dig("merlin_1", "name")
      assert_equal "Merlin", fixture.dig("merlin_2", "name")
    end

    def test_custom_name_that_equals_an_inferred_label_raises
      wizards = []
      error = assert_raise(ArgumentError) do
        generate_for(Wizard.table_name) do
          wizards << Wizard.create!(name: "Merlin")
          wizards << Wizard.create!(name: "Myrddin")
          name(:merlin, wizards.last)
        end
      end

      ids = wizards.map { |wizard| {"id" => wizard.id} }
      assert_equal "Fixture table #{Wizard.table_name} contains record label merlin twice, " \
        "for #{ids.first} and #{ids.last}", error.message
    end

    def test_duplicate_label_error_names_composite_primary_keys
      error = assert_raise(ArgumentError) do
        generate_for(Enchantment.table_name) do
          enchantments = [1, 2].map { |rank| Enchantment.create!(school: "evocation", rank: rank) }
          name(:fire, *enchantments)
        end
      end

      ids = [1, 2].map { |rank| {"school" => "evocation", "rank" => rank} }
      assert_include error.message, "label fire twice, for #{ids.first} and #{ids.last}"
    end

    private

    def generate_for(table_name, &factory)
      force_fixture_generation
      FixtureBuilder.configure do |fbuilder|
        fbuilder.files_to_check = []
        fbuilder.skip_tables = ActiveRecord::Base.connection.tables - [table_name]
        fbuilder.factory(&factory)
      end
    end
  end
end
