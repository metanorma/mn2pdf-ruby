# frozen_string_literal: true

require "spec_helper"
require "json"
require "open3"
require "rbconfig"
require "tmpdir"

# Ractor contract (metanorma/mn2pdf#499): metanorma compiles documents in
# non-main Ractors, so the public API has to run there.
#
# Every example runs in a child Ruby process: once a process has spawned a
# Ractor, later examples in it can fail on lazy class-level state, so the
# suite process never creates one.
RSpec.describe "Ractor conformance" do
  # Runs the block inside Ractor.new in a fresh process and returns the
  # result the block computed. Ractor#take became Ractor#value in Ruby 4.0.
  #
  # The result is handed back through a file, not stdout: mn2pdf prints the
  # java command line to $stdout, and on Ruby 3.4 every Ractor gets its own
  # buffered $stdout (rb_io_prep_stdout) that neither Process.spawn's
  # prefork flush nor the ractor's termination flush synchronously, so that
  # output can land after the parent has already printed.
  def in_child_ractor(args, body)
    Dir.mktmpdir do |dir|
      result_path = File.join(dir, "result")
      script = +"require \"mn2pdf\"\nrequire \"mn2pdf/version\"\n"
      script << "ractor = Ractor.new(*#{args.inspect}) { |*a| #{body} }\n"
      script << "result = RUBY_VERSION.start_with?('3.') ? ractor.take : ractor.value\n"
      script << "File.write(#{result_path.inspect}, result.to_s)\n"

      lib = File.expand_path("../lib", __dir__)
      out, err, status = Open3.capture3(RbConfig.ruby, "-I", lib, "-e", script)
      raise "#{err}#{out}" unless status.success?

      File.read(result_path)
    end
  end

  let(:sample_xml) do
    File.expand_path("fixtures/G.191.xml", __dir__)
  end

  let(:sample_xsl) do
    File.expand_path("fixtures/itu.recommendation.xsl", __dir__)
  end

  it "converts XML to PDF in a non-main Ractor" do
    Dir.mktmpdir do |dir|
      pdf_path = File.join(dir, "G.191.pdf")

      result = in_child_ractor(
        [sample_xml, pdf_path, sample_xsl],
        "Mn2pdf.convert(a[0], a[1], a[2]); " \
        "[File.exist?(a[1]), File.size(a[1]), File.binread(a[1], 5)].inspect",
      )

      exists, size, header = JSON.parse(result)
      expect(exists).to be(true)
      expect(size).to be > 1000
      expect(header).to eq("%PDF-")
      expect(File.binread(pdf_path, 5)).to eq("%PDF-")
    end
  end

  it "answers the mn2pdf JAR version in a non-main Ractor" do
    result = in_child_ractor(
      [],
      "[Mn2pdf.version, Mn2pdf::MN2PDF_JAR_VERSION].inspect",
    )

    version, jar_version = JSON.parse(result)
    expect(Gem::Version.new(version)).to be >= Gem::Version.new("2.0")
    expect(version).to eq(jar_version)
  end
end
