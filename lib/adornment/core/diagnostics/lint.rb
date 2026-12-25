# frozen_string_literal: true

module Adornment
  module Core
    # Heuristic lint for bare annotation constants (loaded on first use).
    #
    # A line holding only `Traced` inside a class body is a constant read: it declares nothing. The
    # lint flags statements directly in a `class` or `module` body that consist only of a constant
    # read or constant path whose text matches a declaration method or type registered on that
    # owner. It evaluates nothing and cannot know intent. A `# adornment:ignore` comment on the
    # statement's line suppresses its diagnostic.
    #
    # Most files have nothing to flag, so each file's text is first tested for a declaration name
    # that ends a statement. Only a file that has one is parsed (with Prism, loaded then).
    module Lint
      # A comment on a statement's line that suppresses its diagnostic.
      IGNORE = /#\s*adornment:ignore\b/

      # The LoadError message when Prism is not available.
      PRISM_MISSING = "the adornment lint reads source with Prism, which cannot be loaded: " \
                      "add gem \"prism\" to your Gemfile"

      # One possible mistake.
      #
      # @!attribute [r] path
      #   @return [String]
      # @!attribute [r] line
      #   @return [Integer]
      # @!attribute [r] owner
      #   @return [String] the enclosing class or module as written in the source
      # @!attribute [r] constant
      #   @return [String] the flagged text
      Diagnostic = Data.define(:path, :line, :owner, :constant) do
        # @return [String]
        def message
          "`#{constant}` alone is a constant read and declares nothing; did you mean `#{constant}()`? " \
            "(add `# adornment:ignore` if intended)"
        end

        # @return [String]
        def to_s = "#{path}:#{line}: in #{owner}: #{message}"
      end

      class << self
        # Lints the files that define `targets`: owners are mapped to their source files, Strings
        # are file paths; every file is read once, and parsed only when {suspect?} says it could
        # hold a bare name.
        # @param targets [Array<Module, String>] registered owners or file paths
        # @return [Array<Diagnostic>]
        # @raise [LoadError] when a file has to be parsed and Prism cannot be loaded
        def run(targets)
          names = Core::AnnotationMethods.live_names
          return [] if names.empty?

          patterns = bare_name_patterns(names)
          files = targets.flat_map { |t| t.is_a?(Module) ? files_for(t) : [File.expand_path(t.to_s)] }.uniq
          suspects = files.select { |f| File.file?(f) && suspect?(File.binread(f), patterns) }
          return [] if suspects.empty?

          owners = Core::Registry.owners
          by_name = owners.select(&:name).to_h { |o| [o.name, o] }
          fallback = nil # every owner's names: needed only for a body whose owner is not registered
          suspects.flat_map do |f|
            lint_file(f, by_name) { fallback ||= owners.flat_map { |o| names_for(o) }.uniq }
          end
        end

        # Patterns for text in which one of `names` could be a whole statement: the name where a
        # statement starts (at the start of a line or after `;`), followed by the end of a
        # statement (end of line, `;`, a comment, `end`). The first pattern leaves the start out:
        # it rejects most files several times faster, and the second one decides the rest. They
        # may match text the parser then clears (a string, a comment); they never miss a statement
        # the lint would flag.
        # @api private
        # @param names [Array<String>] declaration method names and full type names
        # @return [Array(Regexp, Regexp)] for binary strings: the quick pattern, the exact one
        def bare_name_patterns(names)
          name = Regexp.union(names.map(&:b))
          ending = /[ \t\r]*(?:$|;|#|\bend\b)/n
          [/(?:#{name})#{ending}/n, /(?:^|;)[ \t]*(?:#{name})#{ending}/n]
        end

        # @api private
        # @param text [String] a file's bytes
        # @param patterns [Array(Regexp, Regexp)] from {bare_name_patterns}
        # @return [Boolean] whether the file has to be parsed
        def suspect?(text, patterns) = text.match?(patterns[0]) && text.match?(patterns[1])

        # The parser, loaded on first use: Ruby's own copy (Ruby 4.1 and later) or the prism gem.
        # @api private
        # @return [Module]
        # @raise [LoadError] with {PRISM_MISSING}
        def prism
          return ::Ruby::Prism if defined?(::Ruby::Prism)

          require "prism" unless defined?(::Prism.parse_file)
          ::Prism
        rescue LoadError
          raise LoadError, PRISM_MISSING
        end

        # Files that define `owner`: its constant location and its methods' source locations.
        # Sources that are not files (eval strings) are skipped.
        # @api private
        # @param owner [Module]
        # @return [Array<String>] existing file paths
        def files_for(owner)
          paths = []
          if owner.name
            loc = begin
              Object.const_source_location(owner.name)
            rescue NameError
              nil
            end
            paths << loc[0] if loc && !loc.empty?
          end
          [owner, owner.singleton_class].each do |mod|
            (mod.instance_methods(false) + mod.private_instance_methods(false)).each do |name|
              loc = mod.instance_method(name).source_location
              paths << loc[0] if loc
            end
          end
          paths.uniq.select { |p| File.file?(p) }
        end

        # Declaration method names (aliases included) and full type names of the method annotations
        # usable on `owner`.
        # @api private
        # @param owner [Module]
        # @return [Array<String>]
        def names_for(owner)
          Core::AnnotationMethods.types_of(owner).flat_map { |name, type| [name.to_s, type.name].compact }.uniq
        end

        # Parses one file and flags bare constants in class and module bodies.
        # @api private
        # @param path [String]
        # @param by_name [Hash{String => Module}] registered owners by constant name
        # @yieldreturn [Array<String>] the names checked in bodies of unregistered owners
        # @return [Array<Diagnostic>]
        def lint_file(path, by_name)
          result = prism.parse_file(path)
          ignored = result.comments.filter_map { |c| c.location.start_line if c.location.slice.match?(IGNORE) }
          found = []
          walk(result.value, [], by_name) do |statements, owner_name, owner|
            names = nil
            statements.each do |node|
              next unless %i[constant_read_node constant_path_node].include?(node.type)
              next unless (names ||= owner ? names_for(owner) : yield).include?(node.slice)
              next if ignored.include?(node.location.start_line)

              found << Diagnostic.new(path: path, line: node.location.start_line, owner: owner_name, constant: node.slice)
            end
          end
          found
        end

        # Yields each class or module body's statement list with its owner name and registered
        # owner.
        # @api private
        # @param node [Prism::Node]
        # @param nesting [Array<String>] the enclosing constant paths
        # @param by_name [Hash{String => Module}]
        # @yieldparam statements [Array<Prism::Node>]
        # @yieldparam owner_name [String] the nesting as written, joined with `::`
        # @yieldparam owner [Module, nil] the registered owner of that name
        # @return [void]
        def walk(node, nesting, by_name, &)
          case node.type
          when :class_node, :module_node
            inner = nesting + [node.constant_path.slice]
            full = inner.join("::")
            owner = by_name[full] || by_name[node.constant_path.slice]
            yield(node.body.body, full, owner) if node.body&.type == :statements_node
            node.body&.compact_child_nodes&.each { |child| walk(child, inner, by_name, &) }
          when :def_node
            nil # Ruby allows no class or module inside a method body
          else
            node.compact_child_nodes.each { |child| walk(child, nesting, by_name, &) }
          end
        end
      end
    end
  end
end
