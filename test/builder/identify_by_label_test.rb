# frozen_string_literal: true

require_relative "../test_helper"

module BuilderTests
  class IdentifyByLabelTest < Test::Unit::TestCase
    prepend IsolatedFixtureFilesystem

    with_model :Author do
      table do |table|
        table.string :name
        table.string :handle
        table.integer :external_org_id
      end
    end

    with_model :Post do
      table do |table|
        table.string :title
        table.integer :created_by_id
        table.string :author_handle
      end

      model do
        belongs_to :creator, class_name: "Author", foreign_key: :created_by_id, optional: true
        belongs_to :duplicate_creator, class_name: "Author", foreign_key: :created_by_id, optional: true
        belongs_to :author_by_handle, class_name: "Author", foreign_key: :author_handle, primary_key: :handle, optional: true
      end
    end

    with_model :Comment do
      table do |table|
        table.string :body
        table.integer :author_id
        table.integer :parent_id
        table.integer :commentable_id
        table.string :commentable_type
        table.integer :external_account_id
      end

      model do
        belongs_to :author, optional: true
        belongs_to :parent, class_name: "Comment", optional: true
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

    with_model :CompositeEntry do
      table(id: false) do |table|
        table.integer :author_id, null: false
        table.integer :position, null: false
        table.integer :post_id
        table.string :label
      end

      model do
        self.primary_key = [:author_id, :position]
        belongs_to :author, optional: true
        belongs_to :post, optional: true
      end
    end

    with_model :MagicalCreature do
      table do |table|
        table.string :name
        table.string :species
        table.string :powers
        table.json :wizard_data
        table.date :born_on
        table.boolean :deleted, default: false, null: false
      end
    end

    with_model :Sighting do
      table do |table|
        table.string :location
        table.integer :magical_creature_id
      end

      model do
        belongs_to :magical_creature, optional: true
      end
    end

    def test_default_behavior_leaves_id_and_foreign_keys_untouched
      tables = [Author.table_name, Post.table_name]
      force_fixture_generation
      FixtureBuilder.configure do |fbuilder|
        fbuilder.files_to_check = []
        fbuilder.skip_tables = ActiveRecord::Base.connection.tables - tables
        fbuilder.factory do
          @alice = Author.create!(name: "Alice", handle: "alice")
          name(:intro_post, Post.create!(title: "Intro", creator: @alice))
        end
      end

      post_fixture = YAML.safe_load_file(fixture_path("#{Post.table_name}.yml")).fetch("intro_post")
      assert_not_nil post_fixture["id"]
      assert_not_nil post_fixture["created_by_id"]
      assert_false post_fixture.key?("creator")
    end

    def test_identify_by_label_rewrites_belongs_to_with_all_naming_styles_and_round_trips
      tables = [Author.table_name, Post.table_name, Comment.table_name]

      force_fixture_generation
      FixtureBuilder.configure do |fbuilder|
        fbuilder.files_to_check = []
        fbuilder.skip_tables = ActiveRecord::Base.connection.tables - tables
        fbuilder.identify_by_label = true
        fbuilder.name_model_with(Comment) { |record, index| "comment_#{index}" }
        fbuilder.factory do
          # Both @alice (Author) and first Post get auto-increment ID 1, verifying
          # cross-table ID collisions resolve to the right table's label.
          @alice = Author.create!(id: 1, name: "Alice", handle: "alice_h", external_org_id: 1)
          inferred_post = Post.create!(id: 1, title: "Intro", creator: @alice, author_handle: "alice_h")
          root_comment = Comment.create!(
            author: @alice,
            commentable: inferred_post,
            external_account_id: 1,
            body: "Hello"
          )
          Comment.create!(
            author: @alice,
            parent: root_comment,
            commentable: inferred_post,
            body: "Reply"
          )
          Comment.create!(author_id: 999_999, parent_id: nil, body: "Orphan")
        end
      end

      author_fixture = YAML.safe_load_file(fixture_path("#{Author.table_name}.yml")).fetch("alice")
      assert_false author_fixture.key?("id")
      assert_equal 1, author_fixture["external_org_id"]
      assert_false author_fixture.key?("external_org")

      post_fixture = YAML.safe_load_file(fixture_path("#{Post.table_name}.yml")).fetch("intro")
      assert_false post_fixture.key?("id")
      assert_equal "alice", post_fixture["creator"]
      assert_false post_fixture.key?("created_by_id")
      assert_false post_fixture.key?("duplicate_creator")
      assert_equal "alice_h", post_fixture["author_handle"]
      assert_false post_fixture.key?("author_by_handle")

      comment_fixtures = YAML.safe_load_file(fixture_path("#{Comment.table_name}.yml"))
      first_comment = comment_fixtures.fetch("comment_001")
      assert_false first_comment.key?("id")
      assert_equal "alice", first_comment["author"]
      assert_false first_comment.key?("author_id")
      assert_equal "intro (#{Post.name})", first_comment["commentable"]
      assert_false first_comment.key?("commentable_id")
      assert_false first_comment.key?("commentable_type")
      assert_equal 1, first_comment["external_account_id"]
      assert_false first_comment.key?("external_account")

      reply_comment = comment_fixtures.fetch("comment_002")
      assert_equal "comment_001", reply_comment["parent"]
      assert_false reply_comment.key?("parent_id")

      orphan_comment = comment_fixtures.fetch("comment_003")
      assert_equal 999_999, orphan_comment["author_id"]
      assert_false orphan_comment.key?("author")
      assert_true orphan_comment.key?("parent_id")
      assert_nil orphan_comment["parent_id"]

      # Verify every generated table round-trips cleanly through Rails FixtureSet
      Comment.delete_all
      Post.delete_all
      Author.delete_all
      ActiveRecord::FixtureSet.reset_cache
      ActiveRecord::FixtureSet.create_fixtures(fixture_directory, tables)

      loaded_author = Author.find(ActiveRecord::FixtureSet.identify(:alice))
      assert_equal "Alice", loaded_author.name
      assert_equal 1, loaded_author.external_org_id

      loaded_post = Post.find(ActiveRecord::FixtureSet.identify(:intro))
      assert_equal loaded_author.id, loaded_post.created_by_id
      assert_equal "alice_h", loaded_post.author_handle

      loaded_first = Comment.find(ActiveRecord::FixtureSet.identify(:comment_001))
      assert_equal loaded_author.id, loaded_first.author_id
      assert_equal loaded_post.id, loaded_first.commentable_id
      assert_equal Post.name, loaded_first.commentable_type
      assert_equal 1, loaded_first.external_account_id

      loaded_reply = Comment.find(ActiveRecord::FixtureSet.identify(:comment_002))
      assert_equal loaded_first.id, loaded_reply.parent_id
    end

    def test_identify_by_label_supports_custom_primary_key_column
      table_name = CustomKeyRecord.table_name
      force_fixture_generation
      FixtureBuilder.configure do |fbuilder|
        fbuilder.files_to_check = []
        fbuilder.skip_tables = ActiveRecord::Base.connection.tables - [table_name]
        fbuilder.identify_by_label = true
        fbuilder.factory do
          name(:featured_item, CustomKeyRecord.create!(custom_id: 42, title: "Featured"))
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

    def test_identify_by_label_preserves_composite_primary_key_columns
      tables = [Author.table_name, Post.table_name, CompositeEntry.table_name]
      alice_id = nil
      force_fixture_generation
      FixtureBuilder.configure do |fbuilder|
        fbuilder.files_to_check = []
        fbuilder.skip_tables = ActiveRecord::Base.connection.tables - tables
        fbuilder.identify_by_label = true
        fbuilder.factory do
          @alice = Author.create!(name: "Alice")
          alice_id = @alice.id
          post = Post.create!(title: "Intro", creator: @alice)
          name(:intro_post, post)
          name(:first_entry, CompositeEntry.create!(author_id: @alice.id, position: 1, post: post, label: "One"))
        end
      end

      entry_fixture = YAML.safe_load_file(fixture_path("#{CompositeEntry.table_name}.yml")).fetch("first_entry")
      assert_equal alice_id, entry_fixture["author_id"]
      assert_equal 1, entry_fixture["position"]
      assert_false entry_fixture.key?("author")
      assert_equal "intro_post", entry_fixture["post"]
      assert_false entry_fixture.key?("post_id")
    end

    def test_identify_by_label_resolves_skipped_legacy_fixtures
      legacy_fixture_file = test_path("legacy_fixtures/magical_creatures.yml")
      ActiveRecord::FixtureSet.reset_cache
      force_fixture_generation
      FixtureBuilder.configure do |fbuilder|
        fbuilder.files_to_check = []
        fbuilder.legacy_fixtures = [legacy_fixture_file]
        fbuilder.skip_tables = ActiveRecord::Base.connection.tables - [Sighting.table_name]
        fbuilder.identify_by_label = true
        fbuilder.factory do
          alice = MagicalCreature.find_by!(name: "alice")
          name(:ocean_sighting, Sighting.create!(location: "Ocean", magical_creature: alice))
        end
      end

      sighting_fixture = YAML.safe_load_file(fixture_path("#{Sighting.table_name}.yml")).fetch("ocean_sighting")
      assert_false sighting_fixture.key?("id")
      assert_equal "alice_the_mermaid", sighting_fixture["magical_creature"]
      assert_false sighting_fixture.key?("magical_creature_id")
    end
  end
end
