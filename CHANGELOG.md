# Changelog

## 0.6 (Unreleased)

### Added

- Opt-in support for Rails-native labeled fixtures (`identify_by_label = true`,
  `identify_by_label_excluded_column_names`, `name_and_save`, and
  `prepopulate_names_for_identify_by_label`), omitting primary keys and rewriting known
  `*_id` (and polymorphic `*_type`) foreign keys to fixture labels.

- The `spec:fixture_builder:cache_key` Rake task prints the same input key that
  builds record in the manifest, for example to cache generated fixtures in CI.
  Builds now track conventional `fixture_builder.rb` files automatically.
  Existing manifests rebuild once.

- Choose the model for a table explicitly with `model_classes`, or opt in to
  preferring the conventionally named model with `prefer_conventional_models`,
  when scripts or backfills define their own models for an existing table.
  `AmbiguousModelError` names both settings
  ([#135](https://github.com/rdy/fixture_builder/issues/135)).

### Changed

- Require Ruby 3.3 or newer and Rails, Active Record, and Active Support 8.0 or
  newer ([#74](https://github.com/rdy/fixture_builder/pull/74)).
- Keep fixture names compatible with current Ruby versions by tracking row
  counters internally instead of mutating caller-owned strings
  ([#74](https://github.com/rdy/fixture_builder/pull/74)).
- Keep fixture regeneration compatible with Rails 8.2's parsed fixture cache
  ([#77](https://github.com/rdy/fixture_builder/pull/77)).
- Validate cached fixture snapshots with a versioned SHA-256 manifest covering
  both configured source files and generated fixtures, rebuilding stale or
  invalid snapshots and always using SHA-256 instead of MD5 or optional SHA-1
  ([#82](https://github.com/rdy/fixture_builder/pull/82)).
- Coordinate fixture generation across threads and processes so concurrent
  workers reuse one complete snapshot instead of interleaving their writes
  ([#81](https://github.com/rdy/fixture_builder/pull/81)).
- Mark generated fixture files so rebuilds and explicit cleanup remove obsolete
  FixtureBuilder output without deleting unmarked fixtures, and warn before
  replacing an unmarked fixture at a current output path.
- Remove compatibility code for unsupported Rails fixture APIs and rely on the
  current `ActiveRecord::FixtureSet` and database-task fixture path APIs.
- Require Hashdiff 1.0 or newer and remove compatibility with its pre-1.0
  `HashDiff` constant.
- Remove positional `%s` table placeholders from `select_sql` and `delete_sql`
  after their deprecation in FixtureBuilder 0.5.0; use `%<table>s` instead.
- Reserve `_fixture` as a record label: a table whose generated labels include
  it raises `ArgumentError`. Tools that read generated YAML as plain records
  must skip the `_fixture` metadata entry
  ([#116](https://github.com/rdy/fixture_builder/pull/116)).

### Deprecated

- Deprecate the `Configuration#select_sql=` and `Configuration#delete_sql=`
  setters while preserving their behavior throughout FixtureBuilder 0.6. They
  are planned for removal in 0.7 unless users report using them
  ([#94](https://github.com/rdy/fixture_builder/issues/94)).
- Deprecate passing hashes or arrays of fixture tuples to
  `Namer#populate_custom_names` or its `Builder` and `Configuration`
  delegations; support will be removed in FixtureBuilder 0.7.
- Deprecate the `use_sha1_digests` Configuration reader/writer introduced in
  FixtureBuilder 0.5.3.rc1 and the Configuration constructor,
  `FixtureBuilder.configuration`, and `FixtureBuilder.configure` options
  introduced in 0.5.3.rc2. They are ignored because SHA-256 is always used and
  will be removed in FixtureBuilder 0.7
  ([#56](https://github.com/rdy/fixture_builder/pull/56),
  [#57](https://github.com/rdy/fixture_builder/pull/57),
  [#87](https://github.com/rdy/fixture_builder/pull/87); thanks
  [alexzherdev](https://github.com/alexzherdev)).

### Fixed

- Discover loaded Active Record models by their configured table names and write
  Rails-native `_fixture.model_class` metadata for model-backed fixture files,
  including namespaced models and STI roots. Raw SQL fallback and
  ineligible-model files omit that metadata; unresolved metadata can fall
  through to Rails' conventional inference, while unrelated loaded models for
  one table still raise deterministically. Models defined inside a migration
  class, such as the throwaway models data migrations use, are ignored. Explicit
  fixture names follow each model's primary key, including custom and composite
  keys, and are no longer dropped for records with UUID or other string `id`
  values ([#49](https://github.com/rdy/fixture_builder/issues/49),
  [#109](https://github.com/rdy/fixture_builder/issues/109),
  [#116](https://github.com/rdy/fixture_builder/pull/116),
  [#129](https://github.com/rdy/fixture_builder/issues/129)).
- Omit database-generated columns from generated fixtures so Rails can load
  snapshots from tables that have them
  ([#100](https://github.com/rdy/fixture_builder/issues/100)).
- Generate model-backed fixture rows in primary-key order so fixture output
  remains stable, including for models whose primary key is not `id` or is
  composite ([#50](https://github.com/rdy/fixture_builder/pull/50),
  [#72](https://github.com/rdy/fixture_builder/issues/72); thanks
  [jackkinsella](https://github.com/jackkinsella)).
- Make `spec:fixture_builder:clean` honor the configured `fixture_directory`
  and `fixture_builder_file`. Clean now boots the Rails environment, connects
  to the test database, and loads the application's `fixture_builder.rb` files
  without running their factories
  ([#122](https://github.com/rdy/fixture_builder/pull/122)).
- Ignore hand-written YAML in the fixture directory when checking whether
  generated fixtures are stale, so adding, editing, or removing it no longer
  forces a full rebuild. Manifests that recorded hand-written files rebuild once
  after upgrading ([#125](https://github.com/rdy/fixture_builder/pull/125)).
- Load FixtureBuilder's Rake tasks from the gem so an application's own
  `tasks/fixture_builder.rake` file cannot shadow them
  ([#73](https://github.com/rdy/fixture_builder/pull/73)).
- Build fixtures from raw database values and decode JSON and JSONB columns into
  portable values, allowing custom JSON attribute types to round-trip without
  leaking application objects into fixture YAML
  ([#76](https://github.com/rdy/fixture_builder/pull/76)).
- Exclude Rails' `ar_internal_metadata` table from generated fixtures by
  default ([#60](https://github.com/rdy/fixture_builder/pull/60); thanks
  [yujideveloper](https://github.com/yujideveloper)).

### Development

- Add this changelog, use conventional README and license filenames, and expose
  canonical project links and publishing security metadata on RubyGems
  ([#86](https://github.com/rdy/fixture_builder/pull/86)).
- Modernize Ruby syntax and update the test setup for current Active Record APIs
  ([#66](https://github.com/rdy/fixture_builder/pull/66); thanks
  [flyptkarsh](https://github.com/flyptkarsh)).
- Replace Travis CI with GitHub Actions coverage for supported Ruby and Rails
  versions and allowed-failure edge builds
  ([#75](https://github.com/rdy/fixture_builder/pull/75)).
- Adopt StandardRB for linting and include it in the default Rake task
  ([#78](https://github.com/rdy/fixture_builder/pull/78)).
- Add Ruby LSP as a development dependency
  ([#80](https://github.com/rdy/fixture_builder/pull/80)).
- Add contribution guidelines, document supported versions, and update the
  build-status badge
  ([#74](https://github.com/rdy/fixture_builder/pull/74),
  [#75](https://github.com/rdy/fixture_builder/pull/75),
  [#78](https://github.com/rdy/fixture_builder/pull/78)).
- Correct the MIT license attribution
  ([#63](https://github.com/rdy/fixture_builder/pull/63); thanks
  [abrahamparayil](https://github.com/abrahamparayil)).
- Fix the maintainer contact link.

## 0.5.2 - 2019-08-11

Historical release; detailed changes were not recorded.
