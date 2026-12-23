# frozen_string_literal: true

require "tmpdir"

# A declaration written in a class or module body belongs to a method of that body. Once the body
# has ended (normally, or because it raised), a later definition must not take the declaration.
RSpec.describe "a definition after the declaring body has ended" do
  around do |example|
    Dir.mktmpdir("adornment-ended") do |dir|
      @dir = dir
      example.run
    ensure
      force_idle!
    end
  end

  def write(name, body)
    path = File.join(@dir, "#{name}.rb")
    File.write(path, body)
    path
  end

  def load_failing(name, body)
    expect { load write(name, body) }.to raise_error(NameError, /typo/)
  end

  it "raises when a body that failed is reopened in another file, and attaches nothing" do
    load_failing("billing", <<~RUBY)
      class Fx::EndedBilling
        include Adornment[SpecTypes::Tag]
        Tag(name: "admin only")
        raise NameError, "typo"
        def refund = 1
      end
    RUBY
    expect do
      load write("billing_health", <<~RUBY)
        class Fx::EndedBilling
          def health = 1
        end
      RUBY
    end.to raise_error(Adornment::LeftoverAnnotations) { |e|
      expect(e.leftovers.keys).to eq([Fx::EndedBilling])
      expect(e.message).to include("Fx::EndedBilling#health was defined after the body that declared " \
                                   "these had ended", '"admin only"', "billing.rb:3")
    }
    expect(Fx::EndedBilling.annotations_for(:health)).to eq([])
    expect(idle?).to be(true)
  end

  it "raises for a singleton method too" do
    load_failing("single", <<~RUBY)
      class Fx::EndedSingle
        include Adornment[SpecTypes::Tag]
        Tag(name: "stale")
        raise NameError, "typo"
      end
    RUBY
    expect do
      load write("single_later", <<~RUBY)
        class Fx::EndedSingle
          def self.health = 1
        end
      RUBY
    end.to raise_error(Adornment::LeftoverAnnotations, /Fx::EndedSingle\.health was defined after/)
    expect(Fx::EndedSingle.annotations_for(:health, singleton: true)).to eq([])
  end

  it "raises when the later body declares on its own: the stale declaration is not mixed in" do
    load_failing("mixed", <<~RUBY)
      class Fx::EndedMixed
        include Adornment[SpecTypes::Tag]
        Tag(name: "stale")
        raise NameError, "typo"
      end
    RUBY
    expect do
      load write("mixed_later", <<~RUBY)
        class Fx::EndedMixed
          Tag(name: "fresh")
          def health = 1
        end
      RUBY
    end.to raise_error(Adornment::LeftoverAnnotations) { |e|
      expect(e.leftovers[Fx::EndedMixed].map { |p| p.annotation.name }).to eq(%w[stale fresh])
    }
    expect(Fx::EndedMixed.annotations_for(:health)).to eq([])
  end

  it "raises for a leftover at the end of a body when a method is defined from outside" do
    load write("left", <<~RUBY)
      class Fx::EndedLeft
        include Adornment[SpecTypes::Tag]
        Tag(name: "left at the end")
      end
    RUBY
    expect { Fx::EndedLeft.define_method(:later) { 1 } }
      .to raise_error(Adornment::LeftoverAnnotations, /Fx::EndedLeft#later was defined after/)
    expect(Fx::EndedLeft.annotations_for(:later)).to eq([])
  end

  it "raises for a module body as for a class body" do
    load write("mod", <<~RUBY)
      module Fx::EndedMod
        include Adornment[SpecTypes::Tag]
        Tag(name: "left")
      end
    RUBY
    expect { Fx::EndedMod.define_method(:later) { 1 } }.to raise_error(Adornment::LeftoverAnnotations)
  end

  it "raises from a short stack too (a script's top level)" do
    failed = write("short", <<~RUBY)
      class Short
        include Adornment[Tag]
        Tag("stale")
        raise NameError, "typo"
      end
    RUBY
    out, err, status = run_ruby(<<~RUBY)
      require "adornment/core"
      class Tag
        include Adornment::Annotation[]
        def initialize(name) = @name = name
      end
      begin
        load #{failed.inspect}
      rescue NameError
        nil
      end
      begin
        Short.define_method(:later) { 1 }
      rescue Adornment::LeftoverAnnotations => e
        puts e.message.lines.first
      end
      p Short.annotations_for(:later)
    RUBY
    expect(status).to be_success, err
    expect(out).to eq("Short#later was defined after the body that declared these had ended:\n[]\n")
  end

  describe "while the body is still running" do
    it "attaches to methods made by attr_reader, define_method, alias_method and a def in a block" do
      load write("running", <<~RUBY)
        class Fx::EndedRunning
          include Adornment[SpecTypes::Tag]
          Tag(name: "reader")
          attr_reader :reader
          Tag(name: "defined")
          define_method(:defined) { 1 }
          Tag(name: "aliased")
          alias_method :aliased, :defined
          Tag(name: "in a block")
          [1].each { def in_block = 1 }
          Tag(name: "singleton")
          define_singleton_method(:single) { 1 }
        end
      RUBY
      k = Fx::EndedRunning
      expect(%i[reader defined aliased in_block].map { |m| k.annotations_for(m).map(&:name) })
        .to eq([["reader"], ["defined"], ["aliased"], ["in a block"]])
      expect(k.annotations_for(:single, singleton: true).map(&:name)).to eq(["singleton"])
    end

    it "attaches to a method that a macro of another file defines" do
      macros = write("macros", <<~RUBY)
        module Fx::EndedMacros
          def endpoint(name) = build(name)
          def build(name) = define_method(name) { 1 }
          def far(name, frames) = frames.zero? ? define_method(name) { 1 } : far(name, frames - 1)
        end
      RUBY
      load macros
      load write("uses_macro", <<~RUBY)
        class Fx::EndedUsesMacro
          include Adornment[SpecTypes::Tag]
          extend Fx::EndedMacros
          Tag(name: "by a macro")
          endpoint :show
          Tag(name: "many frames away")
          far :index, #{Adornment::Core::Pending::NEAR * 3}
        end
      RUBY
      expect(Fx::EndedUsesMacro.annotations_for(:show).map(&:name)).to eq(["by a macro"])
      expect(Fx::EndedUsesMacro.annotations_for(:index).map(&:name)).to eq(["many frames away"])
    end
  end

  describe "declarations that were not written in a class or module body are not checked" do
    it "a declaration made by a macro of another file attaches to the next definition" do
      load write("declares", <<~RUBY)
        module Fx::EndedDeclares
          def tagged(name) = adorn(SpecTypes::Tag.new(name: name))
        end
      RUBY
      load write("uses_declares", <<~RUBY)
        class Fx::EndedUsesDeclares
          include Adornment[SpecTypes::Tag]
          extend Fx::EndedDeclares
          tagged "by a macro"
          def show = 1
        end
      RUBY
      expect(Fx::EndedUsesDeclares.annotations_for(:show).map(&:name)).to eq(["by a macro"])
    end

    it "a declaration from a block attaches to a definition made after the block returned" do
      k = activated_class
      k.class_eval { Tag(name: "in a block") }
      k.define_method(:later) { 1 }
      expect(k.annotations_for(:later).map(&:name)).to eq(["in a block"])
    end

    it "a declaration from evaluated text attaches to a definition of the body around it" do
      load write("evaluated", <<~RUBY)
        class Fx::EndedEvaluated
          include Adornment[SpecTypes::Tag]
          class_eval 'Tag(name: "from text")'
          def show = 1
        end
      RUBY
      expect(Fx::EndedEvaluated.annotations_for(:show).map(&:name)).to eq(["from text"])
    end
  end
end
