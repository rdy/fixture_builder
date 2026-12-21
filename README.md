FixtureBuilder
==============

[![Build Status](https://github.com/rdy/fixture_builder/actions/workflows/ci.yml/badge.svg)](https://github.com/rdy/fixture_builder/actions/workflows/ci.yml)

> [!NOTE]
> As of August 2026, FixtureBuilder is maintained by
> [Grant Hutchins](https://github.com/nertzy) and
> [Chad Woolley](https://github.com/thewoolleyman). A 0.6 release with some
> long-needed fixes is coming shortly. Follow the
> [maintainer backlog triage plan](doc/plans/2026-08-29-maintainer-backlog-triage.md)
> for current priorities and progress. Contributions are encouraged and warmly
> welcomed.

Based on the code from fixture_scenarios, by Chris Wanstrath. Allows you to build file fixtures from
ordinary Active Record model code, including object mothers such as Factory Bot, to generate
high-performance fixtures that can be shared across your tests and development environment.

The best of all worlds!

* **Speed**: Leverage Rails' high-performance transactional tests and fixtures to avoid test suite
  slowdown as your app's number of tests grows, because creating and persisting data is slow.
* **Maintainability/Reuse/Abstraction**: Use ordinary application code, including object mothers,
  to generate fixtures
* **Flexibility**: You can always fall back to object mothers in tests if needed, or load a fixture
  and modify only an attribute or two without the overhead of creating an entire object dependency graph.
* **Consistency**: Use the exact same fixture data in all environments: test, development, and demo/staging servers.
  Makes reproduction and acceptance testing of bugs/features faster and easier!
* **Simplicity**: Avoid having to maintain and generate `seeds.rb` sample data set separately from your test fixture/factory data set,
  or [pick which of the myriad seeds helper gems to use](https://rubygems.org/search?query=seed).  *Just delete
  `seeds.rb` and forget about it!*

# Requirements

- Ruby 3.3+
- Rails 8.0+

Installing
==========

 1. Install:
   * Directly: `gem install fixture_builder`
   * Bundler:

     ```ruby
     # Gemfile
     group :development, :test do
       gem "fixture_builder"
     end
     ```
 1. Create a file which configures and declares your fixtures (see below for examples)
 1. Require the above file in your `spec_helper.rb` or `test_helper.rb`
 1. If you are using RSpec, ensure you have:
    * Set `ENV["FIXTURES_PATH"] = "spec/fixtures"` in `config/application.rb` so Rails
      database tasks use the same root-relative fixture directory.
    * Set `config.fixture_paths = [Rails.root.join("spec/fixtures")]` in
      `spec/rails_helper.rb`.
    * Set `config.global_fixtures = :all` if you don't want to specify fixtures in every spec file.
 1. You probably also want to use
    [**config.use_transactional_fixtures**](https://rspec.info/features/8-0/rspec-rails/transactions/)
    with RSpec, or
    [**use_transactional_tests**](https://api.rubyonrails.org/classes/ActiveRecord/TestFixtures/ClassMethods.html)
    with Rails tests.
 1. If you are using fixtures in Selenium-based Capybara/Cucumber specs that runs the tests and server in separate processes,
    you probably want to consider setting transactional fixtures to false, and instead using
    [Database Cleaner](https://github.com/DatabaseCleaner/database_cleaner) 
    with `DatabaseCleaner.strategy = :truncation` or `DatabaseCleaner.strategy = :deletion`.

Usage
=====

* When running tests/specs, fixtures will build/rebuild automatically as needed
* `rake spec:fixture_builder:cache_key` to print the fixture input fingerprint without building fixtures
* `rake spec:fixture_builder:build` to build fixtures if they are stale
* `rake spec:fixture_builder:clean` to delete marked FixtureBuilder output
* `rake spec:fixture_builder:rebuild` to force a rebuild of fixtures (just a clean + build)
* `rake db:fixtures:load` to load built fixtures into your development environment (this is a standard Rails rake task)

The `spec:fixture_builder` tasks boot the Rails environment, connect to the test
database, and load every `{spec,test}/**/fixture_builder.rb` once. Everything in
those files except the factories runs when the task starts, including during
`clean`; `build` then runs the factories.

### Caching fixtures in GitHub Actions

Apps can use `RAILS_ENV=test bin/rails spec:fixture_builder:cache_key` to get a
stable key for caching already-built fixtures. The key covers the FixtureBuilder
version, configured sources (including legacy fixtures), and conventional
`fixture_builder.rb` files. It does not depend on generated output or timestamps.

Despite the `spec:` namespace, the task does not run RSpec or Minitest. It boots
Rails and loads `{spec,test}/**/fixture_builder.rb`, not `spec_helper.rb` or
`test_helper.rb`. Put `files_to_check` in that fixture configuration, before
`factory`. If it requires setup from another file, list that file too. Rails
initializers and top-level configuration code still run.

For example, after setting up the test environment, restore the manifest and
the generated YAML together. Use your configured paths; this example assumes a
[separate generated directory](#generated-fixture-ownership) so the cache won’t
overwrite hand-written fixtures.

```yaml
- name: Get fixture cache key
  id: fixtures
  env:
    RAILS_ENV: test
  run: |
    key=$(bin/rails spec:fixture_builder:cache_key)
    echo "key=$key" >> "$GITHUB_OUTPUT"

- uses: actions/cache@v6
  with:
    key: fixtures-${{ steps.fixtures.outputs.key }}
    path: |
      test/generated_fixtures/*.yml
      tmp/fixture_builder.yml

- name: Build or verify fixtures
  env:
    RAILS_ENV: test
  run: bin/rails spec:fixture_builder:build
```

Run `build` even on a cache hit. The input key stays the same if a generated
file is missing or damaged, but the manifest’s output check detects it.

Configuration Example
=====================

`spec/rails_helper.rb` or `test/test_helper.rb`:

```ruby
require_relative 'support/fixture_builder'
```

FixtureBuilder does not depend on Factory Bot. When using it as an object mother, set it up like the
following:

```ruby
# spec/support/fixture_builder.rb 
FixtureBuilder.configure do |fbuilder|
  # FixtureBuilder always checks fixture_builder.rb files under spec/ or test/.
  # Listing this file explicitly is harmless.
  # Rebuild fixtures automatically when these files change:
  fbuilder.files_to_check += Dir["spec/factories/*.rb"]

  # now declare objects
  fbuilder.factory do
    david = FactoryBot.create(:user, unique_name: "david")
    ipod = FactoryBot.create(:product, name: "iPod")
    FactoryBot.create(:purchase, user: david, product: ipod)
  end
end
```    

The block passed to the factory method initiates the creation of the fixture files.
Before yielding to the block, FixtureBuilder cleans out the test database completely.
When the block finishes, it dumps the state of the database into fixtures, like this:

```yaml
# users.yml
_fixture:
  model_class: User
david:
  created_at: 2010-09-18 17:21:23.926511 Z
  unique_name: david
  id: 1

# products.yml
_fixture:
  model_class: Product
i_pod:
  name: iPod
  id: 1

# purchases.yml
_fixture:
  model_class: Purchase
purchase_001:
  product_id: 1
  user_id: 1
```

FixtureBuilder guesses about how to name fixtures based on a prioritized list of attribute names.
You can also hint at a name or manually name an object.  Both of the following lines would
work to rename `purchase_001` to `davids_ipod`:

```ruby
fbuilder.name(:davids_ipod, FactoryBot.create(:purchase, user: david, product: ipod))
@davids_ipod = FactoryBot.create(:purchase, user: david, product: ipod)
```

Another way to name fixtures is to use the name_model_with. To use it you create a block that
returns how you want a certain model name based on the record field.

```ruby
fbuilder.name_model_with(User) do |record|
  [record['first_name'], record['last_name']].join('_')
end
```

For all User fixture {first_name: 'foo', last_name: 'bar'} it would generate `foo_bar` as the fixture name.

There are also additional configuration options that can be changed to override the defaults:

* files_to_check: array of filenames that when changed cause fixtures to be rebuilt
* fixture_builder_file: the pathname of the versioned SHA-256 manifest that binds
  configured source files to generated fixture YAML
* record_name_fields: array of field names to use as a fixture's name prefix, it will use the first matching field it finds
* skip_tables: array of table names to skip building fixtures
* select_sql: sql string to use for select
* delete_sql: sql string to use for deletes

By default these are set as:

```ruby
files_to_check: %w{ db/schema.rb }
fixture_builder_file: Rails.root.join("tmp/fixture_builder.yml")
record_name_fields: %w{ unique_name display_name name title username login }
skip_tables: %w{ schema_migrations ar_internal_metadata }
select_sql: "SELECT * FROM %<table>s"
delete_sql: "DELETE FROM %<table>s"
```

FixtureBuilder omits database-generated columns from snapshots because Rails
fixtures cannot write them.

FixtureBuilder supports Ruby's two
[reference by name](https://docs.ruby-lang.org/en/3.3/format_specifications_rdoc.html#label-Reference+by+Name)
forms for the table placeholder. In `%<table>s`, `table` is the named key and
`s` formats its value as a string. `%{table}` is the alternate named string
replacement and has no trailing `s`. FixtureBuilder passes the quoted table
name as the value in either form:

```ruby
format("SELECT * FROM %<table>s", table: '"users"') # => "SELECT * FROM \"users\""
format("DELETE FROM %{table}", table: '"users"')    # => "DELETE FROM \"users\""
```

Positional `%s` placeholders were deprecated in FixtureBuilder 0.5.0 and are
rejected in 0.6. Assigning `select_sql` or `delete_sql` is deprecated but remains
supported throughout 0.6. The setters are planned for removal in 0.7 unless users
[report using them](https://github.com/rdy/fixture_builder/issues/94).

FixtureBuilder rebuilds fixtures when configured source files or generated fixture
YAML differ from the manifest. This detects stale ignored artifacts left by CI cache
restores, local branch changes, or pulls. Unmarked YAML in the fixture directory is
not part of that check, so adding or editing a hand-written fixture there does not
force a rebuild. Invalid or older manifest formats rebuild
automatically; malformed YAML raises an error instead of being silently replaced.

FixtureBuilder supports parallel testing frameworks by coordinating fixture generation
across threads and processes, so only one worker rebuilds a stale snapshot while the
others wait and reuse the completed result. A failed build leaves no valid manifest,
so a waiter or later run retries. Only the manifest is replaced atomically after
successful fixture generation; the fixture set itself is not published atomically.

Generated Fixture Ownership
===========================

Every generated YAML file starts with
`# Generated by fixture_builder. Do not edit.`. FixtureBuilder uses that exact first
line to identify its output. During a rebuild it removes marked files that are no
longer produced, including fixtures for dropped or newly skipped tables. The explicit
`spec:fixture_builder:clean` task likewise removes only marked YAML files. Unmarked
files are preserved when stale.

When a current output path contains an unmarked file, FixtureBuilder warns before
replacing it and continues the build. A marked file remains generated output even if
its YAML was edited, so a later build may overwrite or delete it. Existing version 1
manifests without marker adoption rebuild once and migrate quietly. Missing, invalid,
or already-adopted manifests do not suppress collision warnings.

The default output directory remains the Rails fixture directory. To keep generated
and hand-authored fixtures separate, configure a sibling directory and register both
fixture roots with your test framework. Do not generate the same fixture-set name in
both roots. For example, if `countries.yml` is hand-authored, skip that table so an
empty generated file does not duplicate it:

```ruby
FixtureBuilder.configure do |fbuilder|
  fbuilder.fixture_directory = Rails.root.join("test/generated_fixtures")
  fbuilder.skip_tables += ["countries"]
end
```

For Minitest, register the generated root in `test/test_helper.rb` after
`rails/test_help` and before declaring `fixtures :all`:

```ruby
require "rails/test_help"

class ActiveSupport::TestCase
  self.fixture_paths += [Rails.root.join("test/generated_fixtures")]
  fixtures :all
end
```

For RSpec with rspec-rails 6.1 or newer, configure both roots in
`spec/rails_helper.rb`:

```ruby
RSpec.configure do |config|
  config.fixture_paths = [
    Rails.root.join("spec/fixtures"),
    Rails.root.join("spec/generated_fixtures")
  ]
  config.global_fixtures = :all # Optional existing RSpec behavior
end
```

Test-loader registration does not configure Rails database tasks. `FIXTURES_PATH` is
one root-relative directory, not a list. To load only generated fixtures in
development, run:

```sh
RAILS_ENV=development FIXTURES_PATH=test/generated_fixtures bin/rails db:fixtures:load
```

Use `spec/generated_fixtures` instead for the RSpec example.
`spec:fixture_builder:clean` removes marked YAML from both the configured
`fixture_directory` and the Rails fixture directory, and deletes the configured
`fixture_builder_file`, so the next build has no manifest-based migration
suppression. Marker migration does not remove historical unmarked duplicates;
inspect or move those manually.

### Model-aware fixture files

FixtureBuilder discovers a loaded Active Record model for each exported table,
including models whose configured table name differs from the conventional name.
A model is eligible when it is concrete, named, uses the exported table and the
same connection pool, and has usable primary keys. Models defined inside a
migration class, such as the throwaway models data migrations use, are ignored.
Independent eligible models that share a table raise `AmbiguousModelError`.

Scripts, rake tasks, and one-off backfills sometimes define their own model for
an existing table, which makes that table ambiguous once the application is
loaded. Choose the model for such a table explicitly, by class or class name:

```ruby
FixtureBuilder.configure do |fbuilder|
  fbuilder.model_classes = {"widgets" => "Widget"}
end
```

A mapped model must pass the same eligibility checks. Alternatively, opt in to
choosing the conventionally named model (`table_name.classify`) whenever exactly
one of the ambiguous models has that name:

```ruby
FixtureBuilder.configure do |fbuilder|
  fbuilder.prefer_conventional_models = true
end
```

Without either setting, ambiguity keeps raising.

The preference cannot help when the real model is namespaced or otherwise not
named `table_name.classify`, such as `Catalog::Widget` for `widgets`. The two
settings combine: `model_classes` entries win for the tables they name, and the
preference handles every other ambiguous table.

```ruby
FixtureBuilder.configure do |fbuilder|
  fbuilder.prefer_conventional_models = true
  fbuilder.model_classes = {"widgets" => "Catalog::Widget"}
end
```

FixtureBuilder writes Rails-native metadata for every model-backed file, so
Rails can select the model without a separate fixture-class mapping. This also
supports conventionally named models, namespaced models, and the root model for
an STI table:

```yaml
_fixture:
  model_class: Catalog::Creature
forest_dweller:
  name: Forest dweller
```

`_fixture` and `model_class` are String YAML keys, and the value is the model's
String name. Rails treats `_fixture` as metadata rather than a record. A model
name still resolves normally when Rails loads the fixture. FixtureBuilder does
not eager-load the application, but it primes conventional model autoloading
before considering already-loaded models.

Rails honors an explicit `set_fixture_class` or `class_names` mapping before
file metadata. If the metadata's class name cannot be resolved, Rails can fall
through to its conventional fixture-name inference. Files for raw SQL fallback
tables and tables with ineligible models omit the metadata; that omission does
not disable Rails' conventional inference, so a raw file whose basename matches
an unrelated model can still be loaded as that model.

Model-aware loading uses Rails' native fixture transformations. For example,
Rails can fill timestamps and primary keys, convert enums, honor STI and
associations, select the model's connection pool, and interpolate `$LABEL` in
string values. This is not a byte-for-byte promise for every special fixture
value.

Tools that consume generated YAML as plain records must exclude the `_fixture`
metadata row. FixtureBuilder reserves `_fixture` as a record label and rejects
it during generation.

### Generated IDs and named foreign keys

Set `identify_by_label = true` to emit Rails-native label-based fixtures using
`ActiveRecord::FixtureSet.identify`:

- Use `name_and_save(:label, Model.new(...))` inside `factory` blocks to assign
  the deterministic `ActiveRecord::FixtureSet.identify(:label)` primary key,
  persist the record, and register its label.
- When dumping YAML, `id` is omitted so Rails derives the same primary key from
  the fixture label on load, and `*_id` foreign-key columns matching a known
  label are rewritten to association references (`author: alice` or, for
  polymorphic associations, `commentable: intro_post (Post)`).
- Use `identify_by_label_excluded_column_names` for `*_id` columns that are not
  fixture references (for example `external_account_id`).
- Use `prepopulate_names_for_identify_by_label` to register labels from hand-written
  fixtures so foreign keys referencing them are also rewritten to labels.

```ruby
FixtureBuilder.configure do |fbuilder|
  fbuilder.identify_by_label = true
  fbuilder.identify_by_label_excluded_column_names = %w[external_account_id]

  fbuilder.factory do
    prepopulate_names_for_identify_by_label(%i[hand_written_org])
    alice = name_and_save(:alice, User.new(name: "Alice"))
    post  = name_and_save(:intro_post, Post.new(title: "Intro", author: alice))
    name_and_save(:intro_comment, Comment.new(author: alice, commentable: post, body: "Hello"))
  end
end
```

Sequence Collisions
===================

One problem with generating your fixtures is that sequences can collide.
When the fixtures are generated only as needed, sometimes the process that
generates the fixtures will be different than the process that runs the tests.
This results in collisions when you still use factories in your tests.

One solution is to explicitly reset the database primary key sequence through Active Record.
You could call this method before you run your factories in the `fixture_builder.rb` block:

```ruby
def reset_pk_sequences
  puts 'Resetting Primary Key sequences'
  ActiveRecord::Base.connection.tables.each do |t|
    ActiveRecord::Base.connection.reset_pk_sequence!(t)
  end
end

```


Tips
====

* Don't use `seeds.rb` (just delete it).  Instead, just use `rake db:fixtures:load` to get fixtures into dev.
* If you want fixture data on a staging/demo environment, either run `db:fixtures:load` on that environment, or
  load fixtures into the dev with `rake db:fixtures:load`, dump the dev database, then load it on your environment.
* Prefer fixtures to factories in tests when possible to keep your test suite fast.
* If you only need to tweak an attribute or two to test an edge case, load the fixture object,
  then just set the attribute on the object (if you don't need it persisted, this is fastest), or
  persist it with `#update!` (only if you need it persisted, which is slower).
* Avoid referring to fixtures by ID. IDs can change when fixtures are regenerated; use fixture labels or
  look records up by a stable attribute instead.
* To set up associations between different types of created fixture model objects, you can
  use a couple of approaches:
  1. When creating fixtures, keep a hash of all created models by type + name (not ID), and then look them up
     out of the hash to use as an associated object when creating subsequent related objects.
  1. Use `MyModel.find_by!(some_unique_field: value)` to find a previously created instance that
     didn't have a name.
* When a table is deleted or skipped, the next rebuild removes its old marked fixture.
  Unmarked stale files are preserved for manual inspection.
* As you build more advanced fixture creation logic for your app's domain and try to DRY it up, you'll probably
  have an easier time if you keep your factory names consistent and exactly matching your model names.
* Modify `bin/setup` to run fixture builder and load your dev database:
      ```ruby
      puts "\n== Building fixtures =="
      system! 'bin/rails spec:fixture_builder:rebuild'
        
      puts "\n== Loading fixtures into dev database =="
      system! 'bin/rails db:fixtures:load'
      ```

More Complete Config Example
============================

As you get more fixtures, you may want to move the creation of fixtures to a separate file.  For example:  

```ruby
# spec/support/fixture_builder.rb 
require_relative 'create_fixtures'

FixtureBuilder.configure do |fbuilder|
  # rebuild fixtures automatically when these files change:
  fbuilder.files_to_check += Dir[
    "spec/factories/*.rb",
    "spec/support/fixture_builder.rb",
    "spec/support/create_fixtures.rb",
  ]

  # now declare objects
  fbuilder.factory do
    CreateFixtures.new(fbuilder).create_all
  end
end

```

Then, you can do more extensive and advanced fixture creation in that class.  Here's
a partial example:

```ruby
# spec/support/create_fixtures.rb 

require "factory_bot_rails"

class CreateFixtures
  include FactoryBot::Syntax::Methods

  attr_accessor :fbuilder, :models, :fixed_time

  def initialize(fbuilder)
    @fbuilder = fbuilder
    @models = {}
    @fixed_time = Time.utc(2015, 3, 14, 9, 2, 6)
  end

  def create_all
    reset_pk_sequences
    create_users
    create_products
    create_purchases
    reset_pk_sequences
  end

  private

  def reset_pk_sequences
    puts 'Resetting Primary Key sequences'
    ActiveRecord::Base.connection.tables.each do |t|
      ActiveRecord::Base.connection.reset_pk_sequence!(t)
    end
  end
  
  def create_users
    # etc...
  end 
  
  # other creation and helper methods to abstract common logic, e.g. 
  # * custom naming rules via #name_model_with
  # * set up associations by storing created model records in a hash so you can retrieve them
  # etc... (hopefully some of these helper patterns can be standardized and included in the gem in the future)
 end 
```

Copyright (c) 2009 Ryan Dy & David Stevenson, released under the MIT license

Currently maintained by [Grant Hutchins](https://github.com/nertzy) and
[Chad Woolley](https://github.com/thewoolleyman).
