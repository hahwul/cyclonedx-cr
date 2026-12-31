require "spec"
require "../../src/cyclonedx/version_gate"

describe CycloneDX::VersionGate do
  it "visits all adjacent siblings after dropping elements and keeps comments" do
    xml = %(<bom><components><component type="library"><tags/><!--keep--><authors/><name>lib</name><hashes><hash alg="Streebog-256">a</hash><hash alg="Streebog-256">b</hash></hashes><evidence><identity><field>name</field></identity><identity><field>purl</field></identity><identity><field>group</field></identity></evidence></component></components></bom>)
    filtered = CycloneDX::VersionGate.filter_xml(xml, "1.5")
    filtered.should contain("<!--keep--><name>lib</name>")
    filtered.should contain("<evidence><identity><field>name</field></identity></evidence>")
    ["tags", "authors", "hashes", "purl", "group"].each { |key| filtered.should_not contain(key) }
  end
end
