# frozen_string_literal: true

RSpec.describe "reflection" do
  let(:service) do
    Class.new do
      include Adornment[SpecTypes::Traced, SpecTypes::Cached, SpecTypes::Tag]

      Traced(span: "service.fetch")
      Cached(ttl: 30)
      def fetch = 1
      Tag(name: "a")
      Tag(name: "b")
      def tagged = 1
      def plain = 1
    end
  end

  it "reads annotations_for, annotation and annotated_with" do
    expect(service.annotations_for(:fetch))
      .to eq([SpecTypes::Traced.new(span: "service.fetch"), SpecTypes::Cached.new(ttl: 30)])
    expect(service.annotation(:fetch, SpecTypes::Cached)).to eq(SpecTypes::Cached.new(ttl: 30))
    expect(service.annotated_with(SpecTypes::Traced)).to eq(fetch: SpecTypes::Traced.new(span: "service.fetch"))
  end

  it "uses arrays for repeatable types and rejects annotation() for them" do
    expect(service.annotated_with(SpecTypes::Tag))
      .to eq(tagged: [SpecTypes::Tag.new(name: "a"), SpecTypes::Tag.new(name: "b")])
    expect { service.annotation(:tagged, SpecTypes::Tag) }.to raise_error(ArgumentError, /repeatable/)
  end

  # "Non-repeatable" is per exact class, and lookups match subclasses.
  it "returns the first match when a lookup by a base type finds annotations of several subtypes" do
    route = Class.new do
      include Adornment::Annotation[]

      def initialize(path) = @path = path
    end
    get = Class.new(route)
    post = Class.new(route)
    k = Class.new do
      include Adornment[Route: route, Get: get, Post: post]

      Get("/a")
      Post("/b")
      Route("/c")
      def x = 1
    end
    expect(k.annotation(:x, route)).to eq(get.new("/a"))
    expect(k.annotated_with(route)).to eq(x: get.new("/a"))
    expect(k.annotation(:x, post)).to eq(post.new("/b"))
    expect(k.annotations_for(:x, route)).to eq([get.new("/a"), post.new("/b"), route.new("/c")])
    k.Get("/a")
    expect { k.Get("/b") }.to raise_error(Adornment::DuplicateAnnotation)
  end

  it "filters by type and returns frozen results" do
    expect(service.annotations_for(:fetch, SpecTypes::Cached)).to eq([SpecTypes::Cached.new(ttl: 30)])
    expect(service.annotations_for(:fetch)).to be_frozen
    expect(service.annotations_for(:plain)).to be_empty.and be_frozen
    expect(service.annotated_with(SpecTypes::Traced)).to be_frozen
    expect(service.declarations_for(:fetch)).to be_frozen
    expect(service.annotation(:plain, SpecTypes::Cached)).to be_nil
  end

  it "lists annotated_with names in the order they first appear along the ancestors" do
    parent = activated_class do
      Meta(label: "b")
      def b = 1
      Meta(label: "a")
      def a = 1
    end
    child = Class.new(parent) do
      Tag(name: "an override without Meta")
      def a = 2
      Meta(label: "c")
      def c = 3
    end
    expect(child.annotated_with(SpecTypes::Meta).keys).to eq(%i[c b])
    expect(child.annotated_with(SpecTypes::Tag).keys).to eq([:a])
    expect(parent.annotated_with(SpecTypes::Meta).keys).to eq(%i[b a])
  end

  describe "annotated_methods" do
    it "returns every annotated method with all its annotations, frozen" do
      expect(service.annotated_methods).to eq(
        fetch: [SpecTypes::Traced.new(span: "service.fetch"), SpecTypes::Cached.new(ttl: 30)],
        tagged: [SpecTypes::Tag.new(name: "a"), SpecTypes::Tag.new(name: "b")]
      )
      expect(service.annotated_methods).to be_frozen
      expect(service.annotated_methods.values).to all(be_frozen)
      expect(service.annotated_methods[:fetch]).to equal(service.annotations_for(:fetch))
    end

    it "reads the resolved method: inherited methods are listed, an unannotated override is not" do
      parent = activated_class do
        Meta(label: "b")
        def b = 1
        Meta(label: "a")
        def a = 1
      end
      child = Class.new(parent) do
        def a = 2
        Tag(name: "c")
        def c = 3
      end
      expect(child.annotated_methods).to eq(c: [SpecTypes::Tag.new(name: "c")], b: [SpecTypes::Meta.new(label: "b")])
      expect(child.annotated_methods.keys).to eq(%i[c b])
      expect(parent.annotated_methods.keys).to eq(%i[b a])
    end

    it "holds what annotated_with returns for each type" do
      types = [SpecTypes::Traced, SpecTypes::Cached, SpecTypes::Tag]
      by_type = types.to_h { |type| [type, service.annotated_with(type)] }
      from_one_pass = types.to_h do |type|
        found = service.annotated_methods.filter_map do |name, annotations|
          matching = annotations.grep(type)
          [name, type.repeatable? ? matching : matching.first] unless matching.empty?
        end
        [type, found.to_h]
      end
      expect(from_one_pass).to eq(by_type)
    end

    it "lists singleton methods when asked, and is empty for an owner with no annotations" do
      k = activated_class do
        Meta(label: "s")
        def self.build = 1
        Meta(label: "i")
        def run = 1
      end
      expect(k.annotated_methods(singleton: true)).to eq(build: [SpecTypes::Meta.new(label: "s")])
      expect(k.annotated_methods).to eq(run: [SpecTypes::Meta.new(label: "i")])
      expect(activated_class.annotated_methods).to eq({}).and be_frozen
    end

    it "leaves out a method the owner no longer defines" do
      k = activated_class do
        Meta(label: "gone")
        def gone = 1
        Meta(label: "kept")
        def kept = 1
        remove_method :gone
      end
      expect(k.annotated_methods.keys).to eq([:kept])
    end

    it "resolves each method once" do
      k = activated_class do
        Meta(label: "one")
        def a = 1
        Tag(name: "two")
        def b = 2
        def plain = 3
      end
      expect(Adornment::Core::Query).to receive(:resolved_entry).twice.and_call_original
      k.annotated_methods
    end
  end

  it "resolves, in annotated_with, only the methods that some entry annotates with the type" do
    k = activated_class do
      Meta(label: "one")
      def a = 1
      4.times do |i|
        Tag(name: i.to_s)
        define_method(:"t#{i}") { i }
      end
    end
    expect(Adornment::Core::Query).to receive(:annotations_for).once.and_call_original
    expect(k.annotated_with(SpecTypes::Meta).keys).to eq([:a])
  end

  it "rejects something that is not an annotation type in annotated_with, as Adornment.annotated_with does" do
    expect { service.annotated_with(Class.new) }.to raise_error(ArgumentError, /is not an annotation type/)
  end

  it "keeps declaration order" do
    expect(service.annotations_for(:tagged).map(&:name)).to eq(%w[a b])
  end

  it "pending_adornments does not clear" do
    service.adorn(SpecTypes::Tag.new(name: "p"))
    expect(service.pending_adornments.map(&:name)).to eq(["p"])
    expect(service.pending_adornments.map(&:name)).to eq(["p"])
    expect { service.verify_adornments! }.to raise_error(Adornment::LeftoverAnnotations)
  end

  it "annotation(name, type) is annotations_for(name, type).first along every kind of chain" do
    types = [SpecTypes::Meta, SpecTypes::Traced, SpecTypes::Cached, SpecTypes::Local]
    base = Class.new do
      include Adornment[*types]

      Meta(label: "base")
      Traced(span: "base")
      Local()
      def a = 1
      Cached(ttl: 1)
      Local()
      def b = 1
      Meta(label: "s")
      def self.c = 1
      Traced(span: "u")
      def u = 1
    end
    mid = Class.new(base) do
      include Adornment[*types]

      Meta(label: "mid")
      # strict: base's Traced and Local stay on base#a
      def a = 2
      # no annotations
      def b = 2
      undef_method :u # a barrier
    end
    prepended = Module.new { def a = 3 }
    leaf = Class.new(mid) { prepend prepended }
    visibility = Class.new(base) { private :a } # an override with no annotations
    [base, mid, leaf, visibility].product(%i[a b c u x], types, [false, true]).each do |owner, name, type, singleton|
      expect(owner.annotation(name, type, singleton: singleton))
        .to equal(owner.annotations_for(name, type, singleton: singleton).first),
            "#{owner.inspect} #{name} #{type} singleton=#{singleton}"
    end
    expect(mid.annotation(:a, SpecTypes::Traced)).to be_nil
    expect(leaf.annotation(:b, SpecTypes::Cached)).to be_nil
    expect(visibility.annotation(:a, SpecTypes::Traced)).to be_nil
    expect(visibility.find_annotation(:a, SpecTypes::Traced)).to eq(SpecTypes::Traced.new(span: "base"))
  end

  it "find_annotation falls back to the nearest overridden method" do
    base = Class.new do
      include Adornment[SpecTypes::Traced, SpecTypes::Cached, SpecTypes::Tag]

      Traced(span: "base")
      Cached(ttl: 1)
      def a = 1
      Traced(span: "u")
      def u = 1
    end
    mid = Class.new(base) do
      Traced(span: "mid")
      def a = 2
      undef_method :u
    end
    leaf = Class.new(mid) { def a = 3 }
    expect(leaf.annotation(:a, SpecTypes::Traced)).to be_nil
    expect(leaf.find_annotation(:a, SpecTypes::Traced)).to eq(SpecTypes::Traced.new(span: "mid"))
    expect(leaf.find_annotation("a", SpecTypes::Cached)).to eq(SpecTypes::Cached.new(ttl: 1))
    expect(leaf.find_annotation(:a, SpecTypes::Local)).to be_nil
    expect(Class.new(mid) { def u = 3 }.find_annotation(:u, SpecTypes::Traced)).to be_nil # undef barrier
    expect(leaf.find_annotation(:missing, SpecTypes::Traced)).to be_nil
    expect { leaf.find_annotation(:a, SpecTypes::Tag) }.to raise_error(ArgumentError, /repeatable; use declarations_for/)
    expect { leaf.find_annotation(:a, Class.new) }.to raise_error(ArgumentError, /not an annotation type/)
  end

  it "accepts string names" do
    expect(service.annotations_for("fetch").size).to eq(2)
  end

  it "reports singleton methods with singleton: true" do
    k = activated_class do
      Meta(label: "s")
      def self.build = 1
    end
    expect(k.annotations_for(:build, singleton: true)).to eq([SpecTypes::Meta.new(label: "s")])
    expect(k.annotations_for(:build)).to be_empty
  end

  it "rejects a type filter that is not a class or module, whether or not the method is annotated" do
    k = activated_class do
      Tag(name: "a")
      def tagged = 1
      def plain = 1
    end
    %i[tagged plain].product([:Tag, false]).each do |name, filter|
      message = /#{Regexp.escape(filter.inspect)} is not an annotation type/
      expect { k.annotations_for(name, filter) }.to raise_error(ArgumentError, message)
      expect { k.own_annotations_for(name, filter) }.to raise_error(ArgumentError, message)
    end
    expect(k.annotations_for(:tagged, Adornment::Annotation)).to eq([SpecTypes::Tag.new(name: "a")]) # any module filters
  end
end
