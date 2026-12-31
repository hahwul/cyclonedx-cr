require "spec"
require "../../src/cyclonedx/validator"

describe CycloneDX::Validator do
  it "checks the emitted document and refreshes gate diagnostics on each call" do
    items = [CycloneDX::Component.new("example", "1", bom_ref: "a", tags: ["label"])]
    bom = CycloneDX::BOM.new(items, "1.4")
    edits = [] of CycloneDX::VersionGate::Violation
    bom.filtered_document(edits).should eq(JSON.parse(bom.to_json))
    edits.should eq(CycloneDX::VersionGate.violations(bom))
    validator = CycloneDX::Validator.new
    validator.validate(bom).should be_true
    validator.warnings.size.should eq(1)
    items << CycloneDX::Component.new("another", "1", bom_ref: "a")
    validator.validate(bom).should be_false
    validator.errors.any?(&.message.includes?("duplicate bom-ref")).should be_true
    validator.warnings.size.should eq(1)
  end
end
