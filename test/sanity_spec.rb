class SanitySpec
  include Theorem::Hypothesis

  before_each do
    IO.popen("rm test/output/test.pdf")
  end

  test "basic generation" do
    Prawn::Document.generate("test/output/test.pdf") do
      image "test/fixtures/duck.png", fit: [500, 500]
    end

    expect(File.exists?("test/output/test.pdf")).to be(true)
  end
end