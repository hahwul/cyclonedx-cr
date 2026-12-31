require "spec"
require "../../src/cyclonedx/version_gate"

describe CycloneDX::VersionGate do
  it "preserves original indices, explicitly empty collections and surviving siblings" do
    source = %({"components":[{"hashes":[{"alg":"Streebog-256"},{"alg":"SHA-256"},{"alg":"Streebog-512"}]},{"hashes":[]},{"hashes":[{"alg":"Streebog-256"}]}]})
    issues = [] of CycloneDX::VersionGate::Violation
    result = CycloneDX::VersionGate.filter_json_any(source, "1.6", issues)
    result.to_json.should eq(%({"components":[{"hashes":[{"alg":"SHA-256"}]},{"hashes":[]},{}]}))
    issues.map(&.path).should eq(["$.components[0].hashes[0]", "$.components[0].hashes[2]", "$.components[2].hashes[0]"])
  end
end
