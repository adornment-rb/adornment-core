# frozen_string_literal: true

RSpec.describe "activation" do
  describe "include Adornment[...]" do
    it "activates the includer with declaration methods and reflection" do
      k = Class.new do
        include Adornment[SpecTypes::Traced, SpecTypes::Cached]

        Traced(span: "s")
        Cached()
        def fetch = 1
      end
      expect(k).to respond_to(:annotations_for)
      expect(k.annotations_for(:fetch).map(&:class)).to eq([SpecTypes::Traced, SpecTypes::Cached])
    end

    it "renames a type with an alias" do
      k = Class.new do
        include Adornment[Cache: SpecTypes::Cached]

        Cache(ttl: 5)
        def fetch = 1
      end
      expect(k.annotations_for(:fetch)).to eq([SpecTypes::Cached.new(ttl: 5)])
      expect(k).not_to respond_to(:Cached)
    end

    it "inspects as Adornment[...]" do
      expect(Adornment[SpecTypes::Traced, Cache: SpecTypes::Cached].inspect)
        .to eq("Adornment[SpecTypes::Traced, Cache: SpecTypes::Cached]")
    end

    it "rejects bare include, extend and prepend" do
      expect { Class.new { include Adornment } }.to raise_error(ArgumentError, /Adornment\[/)
      expect { Class.new { prepend Adornment } }.to raise_error(ArgumentError, /Adornment\[/)
      expect { Class.new { extend Adornment[SpecTypes::Traced] } }.to raise_error(ArgumentError, /include Adornment\[/)
      expect { Class.new { prepend Adornment[SpecTypes::Traced] } }.to raise_error(ArgumentError, /include Adornment\[/)
    end

    it "does not leak Adornment constants through a bare include" do
      k = Class.new
      expect { k.include(Adornment) }.to raise_error(ArgumentError)
      expect(k.ancestors).not_to include(Adornment)
    end

    it "rejects non-annotation types" do
      expect { Adornment[String] }.to raise_error(ArgumentError, /not an annotation type/)
    end
  end

  describe "extend Adornment::Core::Target + use_annotations" do
    it "scopes declaration methods to the owner and its subclasses" do
      service = Class.new do
        extend Adornment::Core::Target

        use_annotations SpecTypes::Traced
      end
      sub = Class.new(service)
      expect(service).to respond_to(:Traced)
      expect(sub).to respond_to(:Traced)
      expect(Object).not_to respond_to(:Traced)
      expect(Class.new).not_to respond_to(:Traced)
      expect(Object.private_methods).not_to include(:Traced)
    end

    it "raises for an anonymous type without an alias" do
      anon = annotation_type
      k = Class.new { extend Adornment::Core::Target }
      expect { k.use_annotations(anon) }.to raise_error(ArgumentError, /alias/)
      k.use_annotations(Anon: anon)
      expect(k).to respond_to(:Anon)
    end

    it "raises on a collision with a singleton method not defined by Adornment" do
      k = Class.new do
        extend Adornment::Core::Target

        def self.Traced = :mine
      end
      expect { k.use_annotations(SpecTypes::Traced) }.to raise_error(ArgumentError, /already exists/)
    end

    it "checks collisions without calling the owner's own respond_to? or method" do
      k = Class.new do
        class << self
          attr_accessor :method # an HTTP verb, say
        end
        include Adornment[SpecTypes::Traced]
      end
      expect { Class.new(k) { include Adornment[SpecTypes::Traced] } }.not_to raise_error
      expect { k.use_annotations(SpecTypes::Traced) }.not_to raise_error
    end

    it "rejects two types that would be declared with the same method name" do
      first = Class.new { include Adornment::Annotation[] }
      second = Class.new { include Adornment::Annotation[] }
      stub_const("Fx::Api::Get", first)
      stub_const("Fx::Rpc::Get", second)
      expect { Class.new { include Adornment[Fx::Api::Get, Fx::Rpc::Get] } }
        .to raise_error(ArgumentError, /Fx::Api::Get and Fx::Rpc::Get would both be declared with Get/)
      expect { Class.new { include Adornment[Fx::Api::Get, Get: Fx::Rpc::Get] } }
        .to raise_error(ArgumentError, /both be declared/)
      expect { Class.new { include Adornment[Fx::Api::Get, RpcGet: Fx::Rpc::Get] } }.not_to raise_error
    end

    it "rejects a second include that gives a declared name to another type, and keeps the first" do
      first = Class.new { include Adornment::Annotation[] }
      second = Class.new { include Adornment::Annotation[] }
      stub_const("Fx::Api::Get", first)
      stub_const("Fx::Rpc::Get", second)
      k = Class.new { include Adornment[Fx::Api::Get] }
      expect { k.include(Adornment[Fx::Rpc::Get]) }
        .to raise_error(ArgumentError, /\.Get already declares Fx::Api::Get, not Fx::Rpc::Get/)
      expect { k.use_annotations(Get: Fx::Rpc::Get) }.to raise_error(ArgumentError, /already declares/)
      k.class_eval do
        Get()
        def index = 1
      end
      expect(k.annotations_for(:index).map(&:class)).to eq([Fx::Api::Get])
      expect { Class.new(k) { include Adornment[Fx::Rpc::Get] } }.not_to raise_error # a subclass's own choice
    end

    it "lets a reloaded type (a new class under the same constant name) replace the old one" do
      stub_const("Fx::Reloaded", Class.new { include Adornment::Annotation[] })
      k = Class.new { include Adornment[Fx::Reloaded] }
      stub_const("Fx::Reloaded", Class.new { include Adornment::Annotation[] })
      expect { k.include(Adornment[Fx::Reloaded]) }.not_to raise_error
      k.class_eval do
        Reloaded()
        def index = 1
      end
      expect(k.annotations_for(:index).map(&:class)).to eq([Fx::Reloaded])
    end

    it "allows a subclass to re-declare the same names" do
      parent = Class.new { include Adornment[SpecTypes::Traced] }
      expect { Class.new(parent) { include Adornment[SpecTypes::Traced] } }.not_to raise_error
    end

    it "only activates classes and modules, and leaves anything else as it was" do
      object = Object.new
      expect { object.extend(Adornment::Core::Target) }.to raise_error(ArgumentError, /classes and modules/)
      expect(object.singleton_class).not_to include(Adornment::Core::Target)
      meta = Class.new.singleton_class
      expect { meta.extend(Adornment::Core::Target) }.to raise_error(ArgumentError)
      expect(meta.singleton_class).not_to include(Adornment::Core::Target)
    end

    it "shares one module of declaration methods between the includers of one Adornment[...]" do
      vocabulary = Adornment[SpecTypes::Traced, Cache: SpecTypes::Cached]
      a = Class.new { include vocabulary }
      b = Class.new { include vocabulary }
      expect(a.method(:Traced).owner).to equal(b.method(:Traced).owner)
      expect(a.method(:Cache).owner).to equal(a.method(:Traced).owner)
      a.class_eval do
        Traced(span: "a")
        def x = 1
      end
      expect(a.annotations_for(:x)).to eq([SpecTypes::Traced.new(span: "a")])
      expect(b.pending_adornments).to be_empty
    end

    it "gives a subclass the vocabulary's type back after an ancestor took the name for another" do
      first = Class.new { include Adornment::Annotation[] }
      other = Class.new { include Adornment::Annotation[] }
      vocabulary = Adornment[Mark: first]
      parent = Class.new { include vocabulary }
      child = Class.new(parent) { use_annotations Mark: other }
      grandchild = Class.new(child) { include vocabulary }
      [[parent, first], [child, other], [grandchild, first]].each do |owner, type|
        owner.class_eval do
          Mark()
          def x = 1
        end
        expect(owner.own_annotations_for(:x).map(&:class)).to eq([type])
      end
    end

    it "declares the vocabulary's type again after a reloaded type replaced it on the owner" do
      stub_const("Fx::Swapped", Class.new { include Adornment::Annotation[] })
      old_type = Fx::Swapped
      vocabulary = Adornment[Fx::Swapped]
      k = Class.new { include vocabulary }
      stub_const("Fx::Swapped", Class.new { include Adornment::Annotation[] })
      k.include(Adornment[Fx::Swapped])
      k.include(vocabulary)
      k.class_eval do
        Swapped()
        def index = 1
      end
      expect(k.annotations_for(:index).map(&:class)).to eq([old_type])
    end
  end

  describe "declaring" do
    it "rejects a block given to a declaration method" do
      k = Class.new { include Adornment[SpecTypes::Traced] }
      expect { k.Traced { nil } }.to raise_error(ArgumentError, /no block/)
      expect(k.pending_adornments).to be_empty
    end

    it "declares with parentheses, without parentheses, and with adorn" do
      k = Class.new do
        include Adornment[SpecTypes::Cached, SpecTypes::Traced]

        Cached ttl: 30
        def a = 1
        adorn SpecTypes::Traced.new(span: "x")
        def b = 1
      end
      expect(k.annotations_for(:a)).to eq([SpecTypes::Cached.new(ttl: 30)])
      expect(k.annotations_for(:b)).to eq([SpecTypes::Traced.new(span: "x")])
    end

    it "a bare constant does not declare" do
      stub_const("TracedC", SpecTypes::Traced)
      k = Class.new do
        include Adornment[TracedC]

        TracedC # rubocop:disable Lint/Void
        def fetch = 1
      end
      expect(k.annotations_for(:fetch)).to be_empty
    end

    it "adorn accepts annotation instances only" do
      k = Class.new { extend Adornment::Core::Target }
      expect { k.adorn(SpecTypes::Traced) }.to raise_error(ArgumentError)
      expect { k.adorn }.to raise_error(ArgumentError)
    end

    it "declares nothing when one of its arguments is not an instance" do
      k = Class.new { include Adornment[] }
      expect { k.adorn(SpecTypes::Traced.new(span: "a"), SpecTypes::Tag) }.to raise_error(ArgumentError, /not an instance/)
      expect(k.pending_adornments).to be_empty
    end
  end
end
