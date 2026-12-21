# frozen_string_literal: true

module Adornment
  module Core
    # Checks on annotation types, shared by the facade, the owner API and reflection.
    # @api private
    module Utils
      # @api private
      # @param type [Class] an annotation type
      # @return [Symbol] the declaration method name of a type without an alias: the last segment of
      #   its constant name
      # @raise [ArgumentError] for a non-annotation type, or an anonymous one
      def self.declaration_name(type)
        check_type!(type)
        name = type.name or raise ArgumentError, "anonymous annotation type #{type.inspect} needs an alias (Name: type)"
        name.split("::").last.to_sym
      end

      # @api private
      # @param types [Array<Class>] annotation types, named after their constants
      # @param aliases [Hash{Symbol, String => Class}] declaration method name => type
      # @return [Hash{Symbol => Class}] declaration method name => type
      # @raise [ArgumentError] for a non-annotation type, an anonymous one without an alias, or two
      #   types given one name
      def self.declaration_names(types, aliases)
        named = {}
        pairs = types.map { |t| [declaration_name(t), t] } + aliases.map { |name, t| [name.to_sym, t] }
        pairs.each do |name, type|
          check_type!(type)
          if named.key?(name) && !named[name].equal?(type)
            raise ArgumentError, "#{named[name].inspect} and #{type.inspect} would both be declared with #{name}; " \
                                 "give one an alias (use_annotations OtherName: #{type.inspect})"
          end
          named[name] = type
        end
        named
      end

      # Raises when an earlier `use_annotations` on `owner` itself (a second include) gave one of
      # these names to another type. A subclass's own names are free, and a type of the same
      # constant name is that type reloaded (Zeitwerk, a reopened class).
      # @api private
      # @param owner [Module]
      # @param named [Hash{Symbol => Class}] declaration method name => type
      # @return [void]
      # @raise [ArgumentError]
      def self.check_redeclared!(owner, named)
        declared = State.of(owner)&.annotation_methods&.types or return
        named.each do |name, type|
          previous = declared[name]
          next if previous.nil? || previous.equal?(type) || (type.name && previous.name == type.name)

          raise ArgumentError, "#{owner.inspect}.#{name} already declares #{previous.inspect}, not #{type.inspect}; " \
                               "give one an alias (use_annotations OtherName: #{type.inspect})"
        end
      end

      # Raises unless `type` is a method annotation type: a class that included
      # `Adornment::Annotation[...]` (the policy module is the only way in).
      # @api private
      # @param type [Object]
      # @return [void]
      # @raise [ArgumentError]
      def self.check_type!(type)
        return if type.is_a?(Class) && type < Annotation

        raise ArgumentError, "#{type.inspect} is not an annotation type; include Adornment::Annotation[...]"
      end

      # @api private
      # @param args [Array] positional arguments
      # @param options [Hash] keyword arguments
      # @return [String] call arguments as written: `Integer, default: 1`
      def self.render_arguments(args, options)
        [*args.map(&:inspect), *options.map { |key, value| "#{key}: #{value.inspect}" }].join(", ")
      end
    end
  end
end
