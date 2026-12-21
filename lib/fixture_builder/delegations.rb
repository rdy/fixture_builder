# frozen_string_literal: true

require "active_support/core_ext/module/delegation"

module FixtureBuilder
  module Delegations
    module Configuration
      def self.included(base)
        methods_to_delegate = %i[fixtures_dir tables]
          .concat(::FixtureBuilder::Configuration::ACCESSIBLE_ATTRIBUTES).flatten
        methods_to_delegate.each do |meth|
          base.delegate(meth, to: :@configuration)
        end
      end
    end

    module Namer
      def self.included(base)
        base.delegate :record_name, :populate_custom_names, :name, :name_and_save,
          :prepopulate_names_for_identify_by_label, to: :@namer
      end
    end
  end
end
