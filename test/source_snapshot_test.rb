# frozen_string_literal: true

require_relative "test_helper"

class SourceSnapshotTest < Test::Unit::TestCase
  def test_hashes_the_declared_file_when_a_symlink_precedes_a_parent_segment
    Dir.mktmpdir do |directory|
      root = Pathname.new(directory)
      root.join("nested/child").mkpath
      root.join("link").make_symlink("nested/child")
      root.join("data").write("unrelated")
      root.join("nested/data").write("used by the factory")
      source = root.join("link/../data").to_s
      snapshot = FixtureBuilder::SourceSnapshot.new([source], root: root)
      assert_equal({"nested/data" => Digest::SHA256.file(source).hexdigest}, snapshot.sources)
    end
  end

  def test_paths_are_relative_to_the_checkout_and_order_and_timestamps_do_not_matter
    Dir.mktmpdir do |directory|
      keys = %w[first second].map do |checkout|
        root = Pathname.new(directory).join(checkout)
        root.mkpath
        Dir.chdir(root) do
          File.write("a", "one")
          File.write("b", "two")
          key = FixtureBuilder::SourceSnapshot.new(%w[a b], root: root).cache_key
          FileUtils.touch("a", mtime: Time.utc(2000))
          assert_equal key, FixtureBuilder::SourceSnapshot.new([root.join("b"), "./a", "b"], root: root).cache_key
          File.rename("a", "c")
          assert_not_equal key, FixtureBuilder::SourceSnapshot.new(%w[c b], root: root).cache_key
          key
        end
      end
      assert_equal keys.first, keys.last
    end
  end
end
