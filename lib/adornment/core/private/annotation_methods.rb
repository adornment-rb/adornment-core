# frozen_string_literal: true

module Adornment
  module Core
    # A set of annotation methods: one per annotation type, named after it (`Traced(...)`),
    # declaring an annotation of that type for the next definition of the receiver. The methods
    # do not depend on the owner, so one module serves every owner it is extended into: each
    # `Adornment[...]` has one for all its includers, and each `use_annotations` call makes its
    # own. A module is complete when it is created and never changes. Extended into the owner, so
    # subclasses inherit the methods and nothing is defined globally.
    # @api private
    class AnnotationMethods < Module
      # Every module that still exists (held weakly): the lint asks it for the names worth
      # looking for.
      LIVE = ObjectSpace::WeakMap.new
      # Guards {LIVE}.
      LIVE_LOCK = Mutex.new

      # @return [Hash{Symbol => Class}] frozen; method name => annotation type
      attr_reader :types

      # Makes the annotation methods `named` usable on `owner`: extends `shared` (or a new module
      # with the names still missing) into it, unless the owner already has every name with that
      # type.
      # @param owner [Module]
      # @param named [Hash{Symbol => Class}] frozen; declaration method name => type
      # @param shared [AnnotationMethods, nil] a module with exactly these methods
      # @return [void]
      # @raise [ArgumentError] for a name the owner itself gave to another type, or one that is a
      #   singleton method not defined by Adornment
      def self.install(owner, named, shared = nil)
        return if named.empty?

        Utils.check_redeclared!(owner, named)
        wanted, shadowing = wanted(owner, named)
        if shared && !wanted.empty?
          owner.extend(shared)
          # A name with no method before now resolves to `shared`. One that shadows another
          # type's method may not, when the owner had extended `shared` earlier: look again.
          wanted = shadowing ? wanted(owner, named).first : State::NO_NAMES
        end
        owner.extend(new(wanted)) unless wanted.empty?
        State.for(owner).declare(named)
      end

      # @param owner [Module]
      # @param named [Hash{Symbol => Class}]
      # @return [Array(Hash{Symbol => Class}, Boolean)] the names that do not declare their type
      #   on `owner` yet, and whether one of them is another type's annotation method now
      # @raise [ArgumentError] for a name that is a singleton method not defined by Adornment
      def self.wanted(owner, named)
        # The singleton class's own method table: the owner's `respond_to?` and `method` may be its own.
        singleton = owner.singleton_class
        wanted = {}
        shadowing = false
        named.each do |name, type|
          if singleton.method_defined?(name) || singleton.private_method_defined?(name)
            holder = singleton.instance_method(name).owner
            unless holder.is_a?(AnnotationMethods)
              raise ArgumentError, "#{owner.inspect}.#{name} already exists and was not defined by Adornment; " \
                                   "declare the type under another name (use_annotations OtherName: #{type.inspect})"
            end
            next if holder.types[name].equal?(type)

            shadowing = true
          end
          wanted[name] = type
        end
        [wanted, shadowing]
      end

      # @param owner [Module]
      # @return [Hash{Symbol => Class}] the annotation methods usable on `owner` (its own and
      #   inherited ones; nearer modules win)
      def self.types_of(owner)
        owner.singleton_class.ancestors.grep(AnnotationMethods).reverse_each.inject({}) { |all, d| all.merge(d.types) }
      end

      # @return [Array<String>] the names of every annotation method that exists, and the full
      #   names of their types
      def self.live_names
        modules = LIVE_LOCK.synchronize { LIVE.keys }
        modules.flat_map { |m| m.types.flat_map { |name, type| [name.to_s, type.name] } }.compact.uniq
      end

      # Defines one method per name, which declares `type.new(*args, **kwargs)` for the next
      # definition of the receiver.
      # @param types [Hash{Symbol => Class}] method name => annotation type (frozen here)
      def initialize(types)
        super()
        @types = types.freeze
        @types.each do |name, type|
          define_method(name) do |*args, **kwargs, &block|
            raise ArgumentError, "#{name}(...) takes no block" if block

            location = caller_locations(1, 1).first # the user's declaration, captured once
            Attachment.declare(self, type.new(*args, **kwargs), location)
          end
        end
        LIVE_LOCK.synchronize { LIVE[self] = true }
      end

      # @return [String] `#<Adornment::Core::AnnotationMethods Traced, Cached>`
      def inspect = "#<Adornment::Core::AnnotationMethods #{@types.keys.join(', ')}>"
      alias to_s inspect
    end
  end
end
