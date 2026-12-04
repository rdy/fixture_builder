# frozen_string_literal: true

require "digest"
require "pathname"
require "fixture_builder/version"

module FixtureBuilder
  # @api private The inputs observed at one point in time, before running any factories.
  class SourceSnapshot
    attr_reader :sources, :cache_key

    def initialize(files, root:)
      root = root.realpath
      paths = relative_paths(files, root)
      @sources = paths.uniq.sort.to_h do |path|
        [path, Digest::SHA256.file(root.join(path)).hexdigest]
      end
      # NUL cannot occur in a filename, so field boundaries are unambiguous.
      @cache_key = Digest::SHA256.hexdigest([VERSION, *@sources.flatten].join("\0"))
    end

    private

    def relative_paths(files, root)
      files.map do |file|
        path = Pathname.new(file)
        # Resolve directory symlinks before `..`, as the filesystem does. Keep
        # the filename itself, even when it is a symlink.
        path.dirname.realpath.join(path.basename).relative_path_from(root).to_s
      end
    end
  end
end
