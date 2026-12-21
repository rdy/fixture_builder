# frozen_string_literal: true

require_relative "../test_helper"

module BuilderTests
  class IdentifyByLabelTest < Test::Unit::TestCase
    prepend IsolatedFixtureFilesystem

    with_model :Author do
      table do |table|
        table.string :name
        table.integer :external_org_id
      end
    end

    with_model :Post do
      table do |table|
        table.string :title
        table.integer :author_id
      end

      model do
        belongs_to :author, optional: true
      end
    end

    with_model :Comment do
      table do |table|
        table.string :body
        table.integer :author_id
        table.integer :commentable_id
        table.string :commentable_type
        table.integer :external_account_id
        table.integer :unregistered_ref_id
      end

      model do
        belongs_to :author, optional: true
        belongs_to :commentable, polymorphic: true, optional: true
      end
    end

    with_model :CustomKeyRecord do
      table(id: false) do |table|
        table.integer :custom_id, null: false
        table.string :title
      end

      model do
        self.primary_key = "custom_id"
      end
    end

    def test_default_behavior_leaves_id_and_foreign_keys_untouched
      tables = [Author.table_name, Post.table_name]
      force_fixture_generation
      FixtureBuilder.configure do |fbuilder|
        fbuilder.files_to_check = []
        fbuilder.skip_tables = ActiveRecord::Base.connection.tables - tables
        fbuilder.factory do
          alice = name_and_save(:alice, Author.new(name: "Alice"))
          name_and_save(:intro_post, Post.new(title: "Intro", author: alice))
        end
      end

      post_fixture = YAML.safe_load_file(fixture_path("#{Post.table_name}.yml")).fetch("intro_post")
      assert_equal ActiveRecord::FixtureSet.identify(:intro_post), post_fixture["id"]
      assert_equal ActiveRecord::FixtureSet.identify(:alice), post_fixture["author_id"]
      assert_false post_fixture.key?("author")
    end

    def test_identify_by_label_omits_id_rewrites_standard_and_polymorphic_fks_and_respects_exclusions
      tables = [Author.table_name, Post.table_name, Comment.table_name]
      hand_written_org_id = ActiveRecord::FixtureSet.identify(:hand_written_org)
      excluded_id = ActiveRecord::FixtureSet.identify(:alice)

      force_fixture_generation
      FixtureBuilder.configure do |fbuilder|
        fbuilder.files_to_check = []
        fbuilder.skip_tables = ActiveRecord::Base.connection.tables - tables
        fbuilder.identify_by_label = true
        fbuilder.identify_by_label_excluded_column_names = %w[external_account_id]
        fbuilder.factory do
          prepopulate_names_for_identify_by_label(%i[hand_written_org])
          alice = name_and_save(:alice, Author.new(name: "Alice", external_org_id: hand_written_org_id))
          post = name_and_save(:intro_post, Post.new(title: "Intro", author: alice))
          name_and_save(
            :intro_comment,
            Comment.new(
              author: alice,
              commentable: post,
              external_account_id: excluded_id,
              unregistered_ref_id: 999,
              body: "Hello"
            )
          )
          name_and_save(:orphan_comment, Comment.new(author_id: nil, body: "Orphan"))
        end
      end

      author_fixture = YAML.safe_load_file(fixture_path("#{Author.table_name}.yml")).fetch("alice")
      assert_false author_fixture.key?("id")
      assert_equal "hand_written_org", author_fixture["external_org"]
      assert_false author_fixture.key?("external_org_id")

      comment_fixtures = YAML.safe_load_file(fixture_path("#{Comment.table_name}.yml"))
      intro_comment = comment_fixtures.fetch("intro_comment")
      assert_false intro_comment.key?("id")
      assert_equal "alice", intro_comment["author"]
      assert_false intro_comment.key?("author_id")
      assert_equal "intro_post (#{Post.name})", intro_comment["commentable"]
      assert_false intro_comment.key?("commentable_id")
      assert_false intro_comment.key?("commentable_type")
      assert_equal excluded_id, intro_comment["external_account_id"]
      assert_false intro_comment.key?("external_account")
      assert_equal 999, intro_comment["unregistered_ref_id"]
      assert_false intro_comment.key?("unregistered_ref")

      orphan_comment = comment_fixtures.fetch("orphan_comment")
      assert_false orphan_comment.key?("id")
      assert_true orphan_comment.key?("author_id")
      assert_nil orphan_comment["author_id"]
      assert_false orphan_comment.key?("author")

      # Verify round-trip loading via ActiveRecord::FixtureSet.create_fixtures
      Author.delete_all
      Post.delete_all
      Comment.delete_all
      ActiveRecord::FixtureSet.reset_cache
      ActiveRecord::FixtureSet.create_fixtures(fixture_directory, [Post.table_name, Comment.table_name])

      loaded_post = Post.find(ActiveRecord::FixtureSet.identify(:intro_post))
      assert_equal ActiveRecord::FixtureSet.identify(:alice), loaded_post.author_id

      loaded_comment = Comment.find(ActiveRecord::FixtureSet.identify(:intro_comment))
      assert_equal ActiveRecord::FixtureSet.identify(:alice), loaded_comment.author_id
      assert_equal ActiveRecord::FixtureSet.identify(:intro_post), loaded_comment.commentable_id
      assert_equal Post.name, loaded_comment.commentable_type
    end

    def test_identify_by_label_supports_custom_primary_key_column
      table_name = CustomKeyRecord.table_name
      force_fixture_generation
      FixtureBuilder.configure do |fbuilder|
        fbuilder.files_to_check = []
        fbuilder.skip_tables = ActiveRecord::Base.connection.tables - [table_name]
        fbuilder.identify_by_label = true
        fbuilder.factory do
          name_and_save(:featured_item, CustomKeyRecord.new(title: "Featured"))
        end
      end

      fixture = YAML.safe_load_file(fixture_path("#{table_name}.yml")).fetch("featured_item")
      assert_false fixture.key?("custom_id")
      assert_equal "Featured", fixture["title"]

      CustomKeyRecord.delete_all
      ActiveRecord::FixtureSet.reset_cache
      ActiveRecord::FixtureSet.create_fixtures(fixture_directory, [table_name])

      loaded = CustomKeyRecord.find(ActiveRecord::FixtureSet.identify(:featured_item))
      assert_equal "Featured", loaded.title
    end
  end
end
