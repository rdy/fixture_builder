# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/rake_task_application"

module TasksTests
  class CacheKeyTest < Test::Unit::TestCase
    include RakeTaskApplication

    data("RSpec layout" => "spec", "Rails test layout" => "test")
    def test_cold_cache_key_is_the_builds_input_key_not_an_output_digest(root)
      config_path = File.join(root, "support/fixture_builder.rb")
      FileUtils.mkdir_p(File.dirname(config_path))
      helper = (root == "spec") ? "spec_helper.rb" : "test_helper.rb"
      File.write(File.join(root, helper), 'raise "loaded the test runner helper"')
      File.write(config_path, <<~RUBY)
        FixtureBuilder.configure do |config|
          config.factory { File.write("built", "yes") }
        end
      RUBY

      output, = capture_output { invoke :cache_key }
      assert_match(/\A[0-9a-f]{64}\n\z/, output)
      assert_path_not_exist "built"
      assert_path_not_exist "tmp/fixture_builder.yml"
      assert_empty Dir.children(@fixtures)

      capture_output { invoke :build }
      manifest = YAML.safe_load_file("tmp/fixture_builder.yml")
      assert_equal output.chomp, manifest.fetch("cache_key")
      assert_path_exist "built"

      config = FixtureBuilder.configuration
      capture_output { config.factory { flunk "unchanged inputs rebuilt" } }
      File.write(File.join(@fixtures, "extra.yml"), MARKER + "unexpected: {}\n")
      assert_equal output.chomp, config.cache_key
      repairs = 0
      capture_output { config.factory { repairs += 1 } }
      assert_equal 1, repairs
      File.write(config_path, "# inline factory changed\n", mode: "a")
      assert_not_equal output.chomp, config.cache_key
      builds = 0
      capture_output { config.factory { builds += 1 } }
      assert_equal 1, builds
      assert_equal config.cache_key, YAML.safe_load_file("tmp/fixture_builder.yml").fetch("cache_key")
    end

    def test_tracks_schema_declared_sources_and_legacy_inputs_before_build
      FileUtils.mkdir_p("db")
      inputs = %w[db/schema.rb factory.rb legacy.yml]
      inputs.each { |file| File.write(file, "original") }
      write_configuration(<<~RUBY)
        FixtureBuilder.configure do |config|
          config.files_to_check += ["factory.rb"]
          config.legacy_fixtures = ["legacy.yml"]
          config.factory { raise "cache lookup ran the factory" }
        end
      RUBY

      output, = capture_output { invoke :cache_key }
      inputs.each do |file|
        File.write(file, "changed")
        assert_not_equal output.chomp, FixtureBuilder.configuration.cache_key, file
        File.write(file, "original")
      end
    end
  end
end
