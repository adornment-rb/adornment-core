# frozen_string_literal: true

require "open3"
require "tmpdir"

RSpec.describe "bare-constant lint" do
  around do |example|
    Dir.mktmpdir("adornment-lint") do |dir|
      @dir = dir
      example.run
    end
  end

  before { stub_const("LintTraced", annotation_type(:span, positional: [:span], defaults: { span: nil })) }

  def load_fixture(name, body)
    path = File.join(@dir, "#{name}.rb")
    File.write(path, body)
    load path
    path
  end

  it "flags a bare constant above a def, with file, line and a suggestion" do
    path = load_fixture("flagged", <<~RUBY)
      class Fx::LintFlagged
        include Adornment[LintTraced]
        LintTraced
        def fetch = 1
      end
    RUBY
    diags = Adornment.lint(Fx::LintFlagged)
    expect(diags.size).to eq(1)
    expect(diags.first).to have_attributes(path: path, line: 3, constant: "LintTraced", owner: "Fx::LintFlagged")
    expect(diags.first.to_s).to include("#{path}:3", "LintTraced()")
  end

  it "flags the full constant path of a registered type" do
    load_fixture("full_path", <<~RUBY)
      class Fx::LintFullPath
        include Adornment[SpecTypes::Traced]
        SpecTypes::Traced
        def fetch = 1
      end
    RUBY
    expect(Adornment.lint(Fx::LintFullPath).map(&:constant)).to eq(["SpecTypes::Traced"])
  end

  it "flags alias names" do
    load_fixture("alias", <<~RUBY)
      class Fx::LintAlias
        include Adornment[Tr: SpecTypes::Traced]
        Tr = 1
        Tr
        def fetch = 1
      end
    RUBY
    expect(Adornment.lint(Fx::LintAlias).map(&:constant)).to eq(["Tr"])
  end

  it "flags a bare name followed by a comment, a semicolon or end" do
    load_fixture("forms", <<~RUBY)
      class Fx::LintForms
        include Adornment[LintTraced]
        LintTraced # a note
        def a = 1
        LintTraced; def b = 1
      end
      class Fx::LintFormsInline; include Adornment[LintTraced]; LintTraced end
    RUBY
    expect(Adornment.lint(Fx::LintForms).map { |d| [d.line, d.owner] })
      .to eq([[3, "Fx::LintForms"], [5, "Fx::LintForms"], [7, "Fx::LintFormsInline"]])
  end

  it "does not parse a file in which no declaration name ends a statement" do
    load_fixture("clean", <<~RUBY)
      class Fx::LintClean
        include Adornment[LintTraced]
        LintTraced()
        def a = LintTraced.name
        LintTraced span: "x"
        def b = "LintTraced in a string"
      end
    RUBY
    expect(Adornment::Core::Lint.prism).not_to receive(:parse_file)
    expect(Adornment.lint(Fx::LintClean)).to be_empty
  end

  it "does not load Prism while there is nothing to parse" do
    path = File.join(@dir, "clean_process.rb")
    File.write(path, <<~RUBY)
      class T; include Adornment::Annotation[]; end
      class K
        include Adornment[T]
        T()
        def a = 1
      end
    RUBY
    out, err, status = run_ruby(<<~RUBY)
      require "adornment/core"
      load #{path.inspect}
      prism = -> { $LOADED_FEATURES.any?(%r{/prism/}) }
      clean = [Adornment.lint(K).size, prism.call]
      File.write(#{path.inspect}, File.read(#{path.inspect}).sub("T()", "T"))
      puts [clean, Adornment.lint(K).size, prism.call].inspect
    RUBY
    expect(status).to be_success, err
    expect(out.strip).to eq("[[0, false], 1, true]")
  end

  it "ignores unrelated constants and non-void uses" do
    load_fixture("clean", <<~RUBY)
      class Fx::LintClean
        include Adornment[LintTraced]
        Comparable
        LIST = [LintTraced]
        x = LintTraced
        LintTraced()
        def fetch = 1
      end
    RUBY
    expect(Adornment.lint(Fx::LintClean)).to be_empty
  end

  it "honours # adornment:ignore" do
    load_fixture("ignored", <<~RUBY)
      class Fx::LintIgnored
        include Adornment[LintTraced]
        LintTraced # adornment:ignore
        def fetch = 1
      end
    RUBY
    expect(Adornment.lint(Fx::LintIgnored)).to be_empty
  end

  it "does not honour the marker inside a string" do
    load_fixture("marker_in_string", <<~RUBY)
      class Fx::LintMarkerInString
        include Adornment[LintTraced]
        LintTraced; NOTE = "# adornment:ignore"
        def fetch = 1
      end
    RUBY
    expect(Adornment.lint(Fx::LintMarkerInString).map(&:line)).to eq([3])
  end

  it "accepts file paths and skips non-file sources" do
    path = load_fixture("by_path", <<~RUBY)
      class Fx::LintByPath
        include Adornment[LintTraced]
        LintTraced
        def fetch = 1
      end
    RUBY
    expect(Adornment.lint(path).size).to eq(1)
    evald = Class.new { include Adornment[LintTraced] }
    evald.class_eval("LintTraced\ndef x = 1", __FILE__, __LINE__)
    expect(Adornment.lint(evald)).to be_empty
  end

  it "is loaded only when it runs" do
    script = <<~RUBY
      require "adornment/core"
      class T; include Adornment::Annotation[]; end
      class K; include Adornment[T]; T(); def x = 1; end
      loaded = -> { $LOADED_FEATURES.any? { |f| f.end_with?("core/diagnostics/lint.rb") } }
      before = loaded.()
      Adornment.lint(K)
      puts [before, loaded.()].inspect
    RUBY
    out, err, status = run_ruby(script)
    expect(status).to be_success, err
    expect(out.strip).to eq("[false, true]")
  end

  it "lints, in verify_all!, a subclass that inherited activation and never declared anything" do
    drain_global_leftovers!
    load_fixture("lint_parent", <<~RUBY)
      class Fx::LintParentOk
        include Adornment[LintTraced]
        LintTraced()
        def ok = 1
      end
    RUBY
    path = load_fixture("lint_child", <<~RUBY)
      class Fx::LintChildOnly < Fx::LintParentOk
        LintTraced
        def index = 1
      end
    RUBY
    expect(Adornment.registered_owners).not_to include(Fx::LintChildOnly)
    expect { Adornment.verify_all!(lint: :error) }.to raise_error(Adornment::LintError, /#{Regexp.escape(path)}:2/)
  ensure
    Adornment.unregister(Fx::LintParentOk) if defined?(Fx::LintParentOk)
  end

  it "keeps the pending declarations when the lint itself fails" do
    drain_global_leftovers!
    k = Class.new { include Adornment[LintTraced] }
    k.LintTraced
    allow(Adornment::Core::Lint).to receive(:run).and_raise(LoadError, "no prism")
    expect { Adornment.verify_all! }.to raise_error(LoadError)
    expect(k.pending_adornments.size).to eq(1)
    expect { Adornment.verify_all!(lint: false) }.to raise_error(Adornment::LeftoverAnnotations)
  end

  describe "severities in verify_all!" do
    before do
      drain_global_leftovers!
      load_fixture("severity", <<~RUBY)
        class Fx::LintSeverity
          include Adornment[LintTraced]
          LintTraced
          def fetch = 1
        end
      RUBY
    end

    after { Adornment.unregister(Fx::LintSeverity) }

    it ":error raises LintError" do
      expect { Adornment.verify_all!(lint: :error) }.to raise_error(Adornment::LintError, /LintTraced/)
    end

    it ":warn (the default) warns" do
      expect { Adornment.verify_all! }.to output(/LintTraced\(\)/).to_stderr
    end

    it "false skips the lint" do
      expect { Adornment.verify_all!(lint: false) }.not_to output.to_stderr
    end
  end
end
