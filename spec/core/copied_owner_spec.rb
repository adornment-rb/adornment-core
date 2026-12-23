# frozen_string_literal: true

# The state lives in an instance variable of the owner, which Class#dup, #clone and some base
# classes copy by reference: each owner still gets a state of its own.
RSpec.describe "an owner that holds another owner's state" do
  it "gives a dup its own entries, starting from the original's" do
    original = activated_class do
      Tag(name: "original")
      def a = 1
    end
    copy = original.dup
    expect(copy.annotations_for(:a).map(&:name)).to eq(["original"])
    copy.class_eval do
      Tag(name: "copy")
      def a = 2
      Tag(name: "new")
      def b = 3
    end
    expect(original.annotations_for(:a).map(&:name)).to eq(["original"])
    expect(original.own_annotated_methods).to eq([:a])
    expect(copy.annotations_for(:a).map(&:name)).to eq(["copy"])
    expect(copy.own_annotated_methods).to eq(%i[a b])
  end

  it "registers a clone that declares" do
    original = activated_class do
      Tag(name: "original")
      def a = 1
    end
    copy = original.clone
    copy.class_eval do
      Tag(name: "copy")
      def b = 2
    end
    expect(Adornment.registered_owners).to include(copy)
    expect(Adornment.annotated_with(SpecTypes::Tag)[copy].keys).to eq(%i[a b])
    expect(Adornment.annotated_with(SpecTypes::Tag)[original].keys).to eq([:a])
  end

  it "starts a subclass empty when its base class copies every class-level variable to it" do
    parent = activated_class do
      def self.inherited(sub)
        super
        instance_variables.each { |iv| sub.instance_variable_set(iv, instance_variable_get(iv).dup) }
      end

      Tag(name: "parent")
      def a = 1
    end
    child = Class.new(parent) do
      def a = 2

      Tag(name: "child")
      def b = 3
    end
    expect(child.own_annotations_for(:a)).to be_empty # an override does not inherit annotations
    expect(child.own_annotated_methods).to eq([:b])
    expect(parent.own_annotated_methods).to eq([:a])
    expect(Adornment.registered_owners).to include(child)
    expect(Adornment::Core::State.of(parent).entries(:instance).keys).to eq([:a])
  end

  it "reads nothing for an override in such a subclass that never declares" do
    parent = activated_class do
      def self.inherited(sub)
        super
        instance_variables.each { |iv| sub.instance_variable_set(iv, instance_variable_get(iv).dup) }
      end

      Tag(name: "parent")
      def a = 1
    end
    child = Class.new(parent) { def a = 2 }

    expect(child.annotations_for(:a)).to be_empty
    expect(child.own_annotated_methods).to be_empty
    expect(child.annotated_with(SpecTypes::Tag)).to be_empty
    expect(parent.annotations_for(:a).map(&:name)).to eq(["parent"])
    expect(Adornment::Core::State.of(child).lock).not_to equal(Adornment::Core::State.of(parent).lock)
  end
end
