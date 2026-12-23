# frozen_string_literal: true

module Adornment
  module Core
    # Per-owner state, held in a hidden instance variable of the owner (so it lives and dies with
    # the owner; nothing global refers to it strongly).
    #
    # Entries (attached annotations) are one Hash per side, written under the lock and read
    # without it. Readers of a single entry get a frozen Array: CRuby runs `Hash#[]` and
    # `Hash#[]=` with Symbol keys atomically under the GVL, so a reader sees the old or the new
    # value. A whole-side read freezes the Hash in place and returns it as the snapshot; the next
    # write copies it into a new mutable Hash first. So writing N names in a row costs O(N) (not
    # O(N^2) as with a copy per write), and at rest only one Hash per side exists.
    #
    # The lock guards the entry writes; no user code runs under it. Pending declarations are not
    # kept here (see {Pending}).
    # @api private
    class State
      # The owner's instance variable that holds its state.
      IVAR = :@__adornment_state__
      # Guards the creation of states (one per owner).
      CREATE_LOCK = Mutex.new
      # The shared empty entry.
      NONE = [].freeze
      # The declared names of an owner that asked for none.
      NO_NAMES = {}.freeze

      # @param owner [Module]
      # @return [State, nil] the state the owner holds; nil when it has none yet. Reads take it
      #   as it is (see {adopt} for an owner that holds another owner's).
      def self.of(owner) = owner.instance_variable_get(IVAR)

      # @param owner [Module]
      # @return [State] the owner's own state, created on first use. Creating it registers the
      #   owner: activation registers too, but a subclass of an activated class inherits the hooks
      #   without being activated, and is registered when it first declares.
      def self.for(owner)
        state = owner.instance_variable_get(IVAR)
        state && state.owner.equal?(owner) ? state : adopt(owner)
      end

      # Gives `owner` a state of its own, registered, before it is written to. An owner can hold
      # another owner's state: `Class#dup` and `#clone` copy the instance variable by reference.
      # Such a copy reads the original's entries (it has the original's methods) until it
      # declares, and then starts from them. A subclass that was handed its superclass's state
      # (a base class copying class-level variables) starts empty: an override does not inherit
      # annotations.
      # @param owner [Module]
      # @return [State]
      def self.adopt(owner)
        CREATE_LOCK.synchronize do
          found = owner.instance_variable_get(IVAR)
          next found if found && found.owner.equal?(owner)

          origin = found&.owner
          state = origin && !(owner.is_a?(Class) && owner < origin) ? found.copy_for(owner) : new(owner)
          owner.instance_variable_set(IVAR, state)
          Registry.register(owner)
          state
        end
      end

      # @return [Module, nil] the class or module this state belongs to; nil for a duplicate
      attr_reader :owner

      # @return [Mutex] guards entry writes and {#declared}
      attr_reader :lock

      # @return [Hash{Symbol => Class}] frozen; the declaration method names the owner itself
      #   asked for (`use_annotations`, `include Adornment[...]`), with their types
      attr_reader :declared

      # @param owner [Module]
      # @param instance [Hash{Symbol => Array<Annotation>}] the instance side's entries
      # @param singleton [Hash{Symbol => Array<Annotation>}] the singleton side's entries
      # @param declared [Hash{Symbol => Class}] frozen
      def initialize(owner, instance = {}, singleton = {}, declared = NO_NAMES)
        @owner = owner
        @lock = Mutex.new
        @instance = instance
        @singleton = singleton
        @declared = declared
      end

      # A duplicate made by someone else (a base class that duplicates its class-level variables
      # into each subclass) belongs to no owner and holds nothing: the subclass reads no
      # annotations from it, and gets its own state when it first declares.
      # @param _original [State]
      def initialize_copy(_original)
        @owner = nil
        @lock = Mutex.new
        @instance = {}
        @singleton = {}
        @declared = NO_NAMES
      end

      # @param owner [Module] a copy of this state's owner
      # @return [State] a state for `owner` with the same entries and declared names (frozen
      #   snapshots: the first write on either side copies them)
      def copy_for(owner) = State.new(owner, entries(:instance), entries(:singleton), @declared)

      # Records declaration method names the owner asked for.
      # @param named [Hash{Symbol => Class}] frozen; declaration method name => type
      # @return [void]
      def declare(named)
        @lock.synchronize do
          # The first set is kept as it is: every includer of one `Adornment[...]` shares it.
          @declared = @declared.empty? ? named : @declared.merge(named).freeze
        end
      end

      # @param side [:instance, :singleton]
      # @param name [Symbol]
      # @return [Array<Annotation>, nil] frozen; nil when the method never took declarations
      def entry(side, name)
        (side == :singleton ? @singleton : @instance)[name]
      end

      # @param side [:instance, :singleton]
      # @return [Hash{Symbol => Array<Annotation>}] frozen snapshot of a side
      def entries(side)
        live = side == :singleton ? @singleton : @instance
        return live if live.frozen?

        @lock.synchronize { (side == :singleton ? @singleton : @instance).freeze }
      end

      # Replaces the entry for `name`.
      # @param side [:instance, :singleton]
      # @param name [Symbol]
      # @param value [Array<Annotation>] frozen
      # @return [nil]
      def set_entry(side, name, value)
        @lock.synchronize { writable(side)[name] = value }
        nil
      end

      # The side's mutable Hash (a frozen snapshot is copied first). Called under the lock.
      # @param side [:instance, :singleton]
      # @return [Hash{Symbol => Array<Annotation>}]
      def writable(side)
        live = side == :singleton ? @singleton : @instance
        return live unless live.frozen?

        live = live.dup
        side == :singleton ? @singleton = live : @instance = live
      end
    end

    # Weak registry of activated owners, for global discovery and verification.
    # `ObjectSpace::WeakMap` is used because `ObjectSpace::WeakKeyMap` cannot enumerate its keys.
    # @api private
    module Registry
      @map = ObjectSpace::WeakMap.new
      @lock = Mutex.new

      class << self
        # @param owner [Module]
        # @return [void]
        def register(owner) = @lock.synchronize { @map[owner] = true }

        # @param owner [Module]
        # @return [void]
        def unregister(owner) = @lock.synchronize { @map.delete(owner) }

        # @return [Array<Module>] the reachable registered owners (a copy)
        def owners = @lock.synchronize { @map.keys }
      end
    end
  end
end
