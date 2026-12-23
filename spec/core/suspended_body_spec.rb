# frozen_string_literal: true

require "tmpdir"

# A body with pending declarations that is waiting for another file to load (an autoloaded
# constant in the next annotation's arguments) has not ended: its declarations are not leftovers.
RSpec.describe "declarations of a body that is waiting for a file to load" do
  around do |example|
    Dir.mktmpdir("adornment-suspended") do |dir|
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

  it "keeps them while the next annotation's argument loads another annotated class" do
    model = write("model", <<~RUBY)
      class Fx::SuspModel
        include Adornment[SpecTypes::Tag]
        Tag(name: "id")
        attr_reader :id
        Tag(name: "title")
        attr_reader :title
      end
    RUBY
    load write("api", <<~RUBY)
      class Fx::SuspApi
        include Adornment[SpecTypes::Traced, SpecTypes::Cached]
        Traced(span: "show")
        Cached(ttl: (load #{model.inspect}; 5))
        def show = 1
      end
    RUBY
    expect(Fx::SuspApi.annotations_for(:show)).to eq([SpecTypes::Traced.new(span: "show"), SpecTypes::Cached.new(ttl: 5)])
    expect(Fx::SuspModel.annotations_for(:title).map(&:name)).to eq(["title"])
    expect(idle?).to be(true)
  end

  it "keeps them while an autoload adds a constant to the owner" do
    page = write("page", <<~RUBY)
      class Fx::SuspOrders
        class Page
          TTL = 3
        end
      end
    RUBY
    load write("orders", <<~RUBY)
      class Fx::SuspOrders
        include Adornment[SpecTypes::Traced, SpecTypes::Cached]
        autoload :Page, #{page.inspect}
        Traced(span: "index")
        Cached(ttl: Page::TTL)
        def index = 1
      end
    RUBY
    expect(Fx::SuspOrders.annotations_for(:index).map(&:class)).to eq([SpecTypes::Traced, SpecTypes::Cached])
    expect(idle?).to be(true)
  end

  it "reads the stack once for a suspended body, however many declarations the loaded file makes" do
    model = write("many", <<~RUBY)
      class Fx::SuspMany
        include Adornment[SpecTypes::Tag]
        5.times { |i| Tag(name: i.to_s); attr_reader :"f\#{i}" }
      end
    RUBY
    expect(Adornment::Core::Pending).to receive(:suspended?).once.and_call_original
    load write("api_many", <<~RUBY)
      class Fx::SuspApiMany
        include Adornment[SpecTypes::Traced, SpecTypes::Cached]
        Traced(span: "show")
        Cached(ttl: (load #{model.inspect}; 5))
        def show = 1
      end
    RUBY
    expect(Fx::SuspMany.own_annotated_methods.size).to eq(5)
    expect(Fx::SuspApiMany.annotations_for(:show).size).to eq(2)
  end

  it "still reports what the loaded file left behind, when the waiting body declares again" do
    model = write("left", <<~RUBY)
      class Fx::SuspLeft
        include Adornment[SpecTypes::Tag]
        Tag(name: "no method follows")
      end
    RUBY
    expect do
      load write("api_left", <<~RUBY)
        class Fx::SuspApiLeft
          include Adornment[SpecTypes::Traced, SpecTypes::Cached]
          Traced(span: "show")
          Cached(ttl: (load #{model.inspect}; 5))
          def show = 1
        end
      RUBY
    end.to raise_error(Adornment::LeftoverAnnotations) { |e| expect(e.leftovers.keys).to eq([Fx::SuspLeft]) }
    expect(idle?).to be(true)
  end

  it "still reports a body that ended, from a file loaded later" do
    load write("ended", <<~RUBY)
      class Fx::SuspEnded
        include Adornment[SpecTypes::Tag]
        Tag(name: "left at the end of the body")
      end
    RUBY
    expect do
      load write("later", <<~RUBY)
        class Fx::SuspLater
          include Adornment[SpecTypes::Tag]
          Tag(name: "fine")
          def ok = 1
        end
      RUBY
    end.to raise_error(Adornment::LeftoverAnnotations) { |e| expect(e.leftovers.keys).to eq([Fx::SuspEnded]) }
  end

  it "still reports a constant the body itself adds, also through const_set" do
    expect do
      load write("direct", <<~RUBY)
        class Fx::SuspDirect
          include Adornment[SpecTypes::Tag]
          Tag(name: "x")
          const_set(:LIMIT, 10)
          def fetch = 1
        end
      RUBY
    end.to raise_error(Adornment::LeftoverAnnotations, /constant LIMIT added/)
  end
end
