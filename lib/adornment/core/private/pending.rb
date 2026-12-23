# frozen_string_literal: true

module Adornment
  module Core
    # Pending declarations: one fiber-local Hash, `{owner => [PendingDeclaration, ...]}`, that
    # compares owners by identity (no user `hash`/`eql?` is called).
    #
    # Declarations wait for the next method definition of the owner they were made on. Nothing
    # traces body ends, so a declaration left behind is found by what happens next. These raise
    # {LeftoverAnnotations} (and clear the pending declarations):
    #
    # - a declaration on another owner while declarations are still pending;
    # - a constant added to the owner while it has pending declarations (a nested
    #   `class Inner`, `X = ...`), via `const_added`.
    #
    # Neither counts while the owner's body is only suspended: it is waiting for a file that is
    # being loaded (an autoloaded constant in the next annotation's arguments). {suspended?} tells
    # the two apart by the frame the declaration was written in, and the stack is read only in
    # these two cases. So the table holds one owner, plus one for each suspended body under it.
    #
    # Declarations left at the end of a body stay pending until one of the above, the owner's
    # next definition, or verification. That definition raises {LeftoverAnnotations} as well when
    # the declarations were written in a class or module body that has ended ({ended?}).
    # Pending declarations are seen only by their own fiber.
    # @api private
    module Pending
      # The fiber-local key of the table.
      KEY = :__adornment_core_pending__
      # The shared empty result.
      NONE = State::NONE
      # Set on an owner's list of declarations: the owner whose declarations found it suspended.
      SUSPENDED_UNDER = :@__adornment_suspended_under__
      # How many frames {ended?} reads before it reads the whole stack.
      NEAR = 8

      # A declaration waiting for the next method definition.
      #
      # The caller location is kept as captured and formatted only when it is read (diagnostics).
      class PendingDeclaration
        # @return [Adornment::Annotation]
        attr_reader :annotation

        # @api private
        # @param annotation [Adornment::Annotation]
        # @param location [Thread::Backtrace::Location, nil] the declaration's caller location
        def initialize(annotation, location)
          @annotation = annotation
          @location = location
          freeze
        end

        # @return [String, nil] `path:line` of the declaration
        def location
          loc = @location
          loc && "#{loc.path}:#{loc.lineno}"
        end

        # @api private
        # @return [Thread::Backtrace::Location, nil] the location as captured
        def raw_location = @location

        # @return [String] `#<Adornment::Core::Pending::PendingDeclaration #<Traced> at path:line>`
        def inspect = "#<Adornment::Core::Pending::PendingDeclaration #{@annotation.inspect}#{" at #{location}" if @location}>"
        alias to_s inspect
      end

      extend self

      # @return [Hash{Module => Array<PendingDeclaration>}] this fiber's table (created on first
      #   use, compared by identity)
      def table
        Thread.current[KEY] ||= {}.compare_by_identity
      end

      # @return [Boolean] whether this fiber has no pending declarations at all
      def empty? = table.empty?

      # @param owner [Module]
      # @return [Boolean] whether `owner` has pending declarations in this fiber
      def for?(owner)
        t = Thread.current[KEY] # not `table`: asking creates nothing
        !t.nil? && t.key?(owner)
      end

      # Queues `annotation`, declared at `location`, for `owner`.
      # @param owner [Module]
      # @param annotation [Adornment::Annotation]
      # @param location [Thread::Backtrace::Location, nil]
      # @return [nil]
      # @raise [LeftoverAnnotations] when another owner, whose body is not suspended, still has
      #   pending declarations
      # @raise [DuplicateAnnotation] for a second non-repeatable annotation of one type (the
      #   owner's pending declarations are cleared first)
      def push!(owner, annotation, location)
        t = table
        report_ended!(t, owner) unless t.empty? || (t.size == 1 && t.key?(owner))

        declarations = (t[owner] ||= [])
        type = annotation.class

        if !type.repeatable? && declarations.any? { |p| p.annotation.instance_of?(type) }
          t.delete(owner)

          raise DuplicateAnnotation, "#{owner.inspect}: #{annotation.class.short_name} declared twice " \
                                     "for one method (it is not repeatable); pending declarations cleared"
        end
        declarations << PendingDeclaration.new(annotation, location)
        nil
      end

      # @param owner [Module]
      # @return [Array<PendingDeclaration>] the owner's declarations (removed)
      def take(owner)
        t = table
        return NONE if t.empty?

        t.delete(owner) || NONE
      end

      # @param owner [Module]
      # @return [Array<PendingDeclaration>] the owner's declarations (not removed)
      def peek(owner)
        t = table
        t[owner] || NONE
      end

      # @return [Hash{Module => Array<PendingDeclaration>}] every pending declaration (removed)
      def take_all
        t = table
        return {} if t.empty?

        left = t.dup
        t.clear
        left
      end

      # A constant was added to `owner`: its pending declarations can no longer attach, unless
      # the owner's body is suspended and the constant comes from the file being loaded.
      # @param owner [Module]
      # @param name [Symbol] the constant
      # @return [nil]
      # @raise [LeftoverAnnotations] when `owner` has pending declarations (they are cleared)
      def const_added(owner, name)
        return unless for?(owner)
        return if suspended?(table[owner], caller_locations(1))

        raise LeftoverAnnotations.new({ owner => take(owner) }, "constant #{name} added to #{owner.inspect} " \
                                                                "while declarations were pending")
      end

      # `owner` declares while other owners have pending declarations: raises for those whose body
      # has ended. Everything pending is cleared first, since the error unwinds the suspended
      # bodies too. A suspended owner's declarations remember the verdict, so the stack is read
      # once per suspended body, not once per declaration of the file being loaded.
      # @param table [Hash{Module => Array<PendingDeclaration>}] this fiber's table
      # @param owner [Module] the owner declaring now
      # @return [void]
      # @raise [LeftoverAnnotations]
      def report_ended!(table, owner)
        stack = nil
        ended = nil
        table.each do |other, declarations|
          next if other.equal?(owner) || declarations.instance_variable_get(SUSPENDED_UNDER).equal?(owner)

          if suspended?(declarations, stack ||= caller_locations(1))
            declarations.instance_variable_set(SUSPENDED_UNDER, owner)
          else
            (ended ||= {}.compare_by_identity)[other] = declarations
          end
        end
        return unless ended

        table.clear
        raise LeftoverAnnotations.new(ended, "#{owner.inspect} got a declaration while other declarations were pending")
      end

      # Whether the body that made `declarations` has ended, so the definition being added now is
      # not the method below them. A definition from the declaration's own file is taken as the
      # same body, which is one comparison for every `def` and `attr_reader` written under an
      # annotation. For any other file the stack is read, and only for declarations written
      # directly in a class or module body of a file: such a frame leaves the stack only when
      # its body ends, normally or by an error. Declarations made anywhere else (a block, a
      # method of another file, evaluated text) are not checked, since their frame returns
      # before the definition.
      # @param declarations [Array<PendingDeclaration>] one owner's pending declarations
      # @param defining [Thread::Backtrace::Location, nil] the frame that adds the definition:
      #   the body for a `def`, a C frame with the body's path for `attr_reader`
      # @return [Boolean]
      def ended?(declarations, defining)
        declared = declarations.first.raw_location or return false
        path = declared.path
        return false if defining && defining.path == path

        label = declared.label
        # Evaluated text has a body's label too, and no file of its own.
        return false unless label.start_with?("<class:", "<module:") && declared.absolute_path

        # A macro that defines the method sits a few frames above the body: look there first.
        near = caller_locations(2, NEAR)
        return false if on?(near, path, label)

        near.size < NEAR || !on?(caller_locations(2 + NEAR), path, label)
      end

      # @param frames [Array<Thread::Backtrace::Location>]
      # @param path [String]
      # @param label [String]
      # @return [Boolean] whether one of `frames` is the frame with this path and label
      def on?(frames, path, label) = frames.any? { |frame| frame.path == path && frame.label == label }

      # Whether the body that made `declarations` is still running, underneath a file that is
      # being loaded: the frame of the first declaration (same path and label) is on the stack,
      # with a file's top-level frame above it. A declaration made through a method of another
      # file (a macro calling `adorn`) has no such frame, and is never suspended.
      # @param declarations [Array<PendingDeclaration>] one owner's pending declarations
      # @param stack [Array<Thread::Backtrace::Location>] the current stack, innermost first
      # @return [Boolean]
      def suspended?(declarations, stack)
        declared = declarations.first.raw_location or return false
        path = declared.path
        label = declared.label
        loading = false
        stack.each do |frame|
          frame_label = frame.label
          return loading if frame_label == label && frame.path == path

          loading ||= frame_label.start_with?("<top ") || frame_label == "<main>"
        end
        false
      end
    end
  end
end
