require "spec"
require "../../src/cyclonedx/bom"
require "../../src/cyclonedx/metadata"
require "../../src/cyclonedx/validator"
require "../../src/cyclonedx/annotation"
require "../../src/cyclonedx/declaration"
require "../support/schema_validation"

# Normalises a serialized BOM so two outputs can be compared on their *core*
# structure only (the per-version `specVersion`/`$schema` and the random
# `serialNumber` are masked out).
private def normalize_core(json : String) : String
  json
    .gsub(/"\$schema":"[^"]+"/, %("$schema":"X"))
    .gsub(/"specVersion":"[^"]+"/, %("specVersion":"X"))
    .gsub(/"serialNumber":"[^"]+"/, %("serialNumber":"X"))
end

# Builds a bare "shards-generator"-shaped BOM using only core fields.
private def core_bom(version : String) : CycloneDX::BOM
  tool = CycloneDX::Tool.new(vendor: "hahwul", name: "cyclonedx-cr", version: "1.3.0")
  main = CycloneDX::Component.new(
    component_type: "application", name: "myapp", version: "1.0",
    licenses: [CycloneDX::License.new(id: "MIT")] of CycloneDX::License | CycloneDX::LicenseExpression,
    external_references: [CycloneDX::ExternalReference.new(ref_type: "vcs", url: "https://github.com/x/y")],
    bom_ref: "myapp@1.0"
  )
  md = CycloneDX::Metadata.new(component: main, tools: [tool], timestamp: "2024-01-01T00:00:00Z")
  dep = CycloneDX::Component.new(
    name: "lib-a", version: "2.0", purl: "pkg:github/x/a@2.0",
    bom_ref: "lib-a@2.0", scope: "required",
    hashes: [CycloneDX::Hash.new(algorithm: "SHA-256", content: "deadbeef" * 8)]
  )
  graph = [
    CycloneDX::Dependency.new(ref: "myapp@1.0", depends_on: ["lib-a@2.0"]),
    CycloneDX::Dependency.new(ref: "lib-a@2.0"),
  ]
  CycloneDX::BOM.new([dep], version, metadata: md, dependencies: graph)
end

# Builds a one-component BOM whose only license is a `LicenseExpression`
# carrying the 1.6-only `bom-ref` and `acknowledgement` fields.
private def expr_bom(version : String) : CycloneDX::BOM
  expr = CycloneDX::LicenseExpression.new(
    expression: "MIT OR Apache-2.0", bom_ref: "expr-1", acknowledgement: "concluded"
  )
  comp = CycloneDX::Component.new(
    name: "lib", version: "1.0",
    licenses: [expr] of CycloneDX::License | CycloneDX::LicenseExpression
  )
  CycloneDX::BOM.new([comp], version)
end

describe CycloneDX::VersionGate do
  it "keeps dependency graph nodes after removing provides in 1.4 and 1.5" do
    library = CycloneDX::Component.new(name: "library", bom_ref: "library")
    api = CycloneDX::Component.new(name: "api", bom_ref: "api")
    graph = [CycloneDX::Dependency.new(ref: "library", provides: ["api"])]

    {"1.4", "1.5", "1.6", "1.7"}.each do |version|
      bom = CycloneDX::BOM.new([library, api], version, dependencies: graph)
      xml = bom.to_xml
      json = JSON.parse(bom.to_json)["dependencies"].as_a.first
      json["ref"].should eq("library")
      if version.in?("1.4", "1.5")
        xml.should contain(%(<dependencies><dependency ref="library"/></dependencies>))
        json["provides"]?.should be_nil
      else
        xml.should contain(%(<dependency ref="library"><provides ref="api"/></dependency>))
        json["provides"].should eq(JSON.parse(%(["api"])))
      end
      assert_schema_valid(bom, "dependency graph after version gating")
    end
  end

  describe "(a) metadata.lifecycles / bom.annotations gating" do
    it "does NOT emit lifecycles or annotations when declared as 1.4" do
      lc = CycloneDX::Lifecycle.new(phase: "build")
      md = CycloneDX::Metadata.new(lifecycles: [lc], timestamp: "2024-01-01T00:00:00Z")
      ann = CycloneDX::Annotation.new(text: "Reviewed")
      bom = CycloneDX::BOM.new([] of CycloneDX::Component, "1.4", metadata: md, annotations: [ann])

      json = bom.to_json
      json.should_not contain(%("lifecycles"))
      json.should_not contain(%("annotations"))

      xml = bom.to_xml
      xml.should_not contain("<lifecycles>")
      xml.should_not contain("<annotations>")
    end

    it "DOES emit lifecycles and annotations when declared as 1.5" do
      lc = CycloneDX::Lifecycle.new(phase: "build")
      md = CycloneDX::Metadata.new(lifecycles: [lc], timestamp: "2024-01-01T00:00:00Z")
      ann = CycloneDX::Annotation.new(text: "Reviewed")
      bom = CycloneDX::BOM.new([] of CycloneDX::Component, "1.5", metadata: md, annotations: [ann])

      json = bom.to_json
      json.should contain(%("lifecycles"))
      json.should contain(%("annotations"))

      xml = bom.to_xml
      xml.should contain("<lifecycles>")
      xml.should contain("<annotations>")
    end
  end

  describe "(b) 1.6-only component / license fields gated under 1.4 and 1.5" do
    it "strips component tags, cryptoProperties, authors array, and license bom-ref under 1.4" do
      comp = CycloneDX::Component.new(
        name: "lib", version: "1.0.0",
        tags: ["a", "b"],
        authors: [CycloneDX::OrganizationalContact.new(name: "Jane")],
        crypto_properties: CycloneDX::CryptoProperties.new(asset_type: "algorithm"),
        author: "single-author-string",
        licenses: [CycloneDX::License.new(id: "MIT", bom_ref: "lic-1", acknowledgement: "declared")] of CycloneDX::License | CycloneDX::LicenseExpression
      )
      bom = CycloneDX::BOM.new([comp], "1.4")

      json = bom.to_json
      json.should_not contain(%("tags"))
      json.should_not contain(%("cryptoProperties"))
      json.should_not contain(%("authors"))
      json.should_not contain(%("bom-ref":"lic-1"))
      json.should_not contain(%("acknowledgement"))
      # the single `author` string is older than 1.6 and must be kept
      json.should contain(%("author":"single-author-string"))

      xml = bom.to_xml
      xml.should_not contain("<tags>")
      xml.should_not contain("<authors>")
      xml.should_not contain("<cryptoProperties>")
      xml.should_not contain(%(bom-ref="lic-1"))
      xml.should_not contain("acknowledgement=")
      xml.should contain("<author>single-author-string</author>")
    end

    it "strips 1.6-only fields under 1.5 but keeps 1.5 fields (modelCard, license bom-ref)" do
      comp = CycloneDX::Component.new(
        name: "lib", version: "1.0.0",
        tags: ["a"],
        authors: [CycloneDX::OrganizationalContact.new(name: "Jane")],
        crypto_properties: CycloneDX::CryptoProperties.new(asset_type: "algorithm"),
        model_card: CycloneDX::ModelCard.new(bom_ref: "mc-1"),
        licenses: [CycloneDX::License.new(id: "MIT", bom_ref: "lic-1", acknowledgement: "declared")] of CycloneDX::License | CycloneDX::LicenseExpression
      )
      bom = CycloneDX::BOM.new([comp], "1.5")

      json = bom.to_json
      json.should_not contain(%("tags"))
      json.should_not contain(%("cryptoProperties"))
      json.should_not contain(%("authors"))
      # license bom-ref is a 1.5 field, so it is kept at 1.5 ...
      json.should contain(%("bom-ref":"lic-1"))
      # ... but acknowledgement is 1.6-only, so it is stripped at 1.5
      json.should_not contain(%("acknowledgement"))
      # modelCard is 1.5+, so it stays at 1.5
      json.should contain(%("modelCard"))
    end

    it "emits all 1.6 fields when declared as 1.6" do
      comp = CycloneDX::Component.new(
        name: "lib", version: "1.0.0",
        tags: ["a"],
        authors: [CycloneDX::OrganizationalContact.new(name: "Jane")],
        crypto_properties: CycloneDX::CryptoProperties.new(asset_type: "algorithm"),
        licenses: [CycloneDX::License.new(id: "MIT", bom_ref: "lic-1", acknowledgement: "declared")] of CycloneDX::License | CycloneDX::LicenseExpression
      )
      bom = CycloneDX::BOM.new([comp], "1.6")

      json = bom.to_json
      json.should contain(%("tags"))
      json.should contain(%("cryptoProperties"))
      json.should contain(%("authors"))
      json.should contain(%("bom-ref":"lic-1"))
      json.should contain(%("acknowledgement"))
    end
  end

  describe "(c) bare shards-generator output stays schema-shaped across versions" do
    it "produces identical core JSON for 1.4 / 1.5 / 1.6" do
      j14 = normalize_core(core_bom("1.4").to_json)
      j15 = normalize_core(core_bom("1.5").to_json)
      j16 = normalize_core(core_bom("1.6").to_json)

      j14.should eq(j15)
      j15.should eq(j16)
    end

    it "keeps all core fields present at every version" do
      %w[1.4 1.5 1.6].each do |v|
        json = core_bom(v).to_json
        json.should contain(%("bomFormat":"CycloneDX"))
        json.should contain(%("specVersion":"#{v}"))
        json.should contain(%("serialNumber":"urn:uuid:))
        json.should contain(%("timestamp"))
        json.should contain(%("tools"))
        json.should contain(%("bom-ref":"myapp@1.0"))
        json.should contain(%("type":"application"))
        json.should contain(%("purl":"pkg:github/x/a@2.0"))
        json.should contain(%("scope":"required"))
        json.should contain(%("licenses"))
        json.should contain(%("hashes"))
        json.should contain(%("externalReferences"))
        json.should contain(%("dependencies"))
      end
    end

    it "produces a bare BOM that has no gating violations at any version" do
      %w[1.4 1.5 1.6].each do |v|
        validator = CycloneDX::Validator.new
        validator.validate(core_bom(v)).should be_true
        validator.errors.should be_empty
      end
    end
  end

  # A field the gate can strip leaves the output schema-valid, so it is reported
  # as a warning rather than an error: the BOM is over-specified for the declared
  # version, not invalid. Only what the gate cannot repair fails `validate`.
  describe "(d) validator flags a 1.6 field set under specVersion 1.4" do
    it "reports gating warnings for component and bom-level 1.6 fields" do
      comp = CycloneDX::Component.new(
        name: "lib", version: "1.0.0",
        tags: ["a"],
        crypto_properties: CycloneDX::CryptoProperties.new(asset_type: "algorithm"),
        authors: [CycloneDX::OrganizationalContact.new(name: "Jane")]
      )
      defs = CycloneDX::Definitions.new(standards: [CycloneDX::DefinitionStandard.new(name: "NIST")])
      bom = CycloneDX::BOM.new([comp], "1.4", definitions: defs)

      validator = CycloneDX::Validator.new
      # All four are strippable, so the document stays valid.
      validator.validate(bom).should be_true

      warnings = validator.warnings
      warnings.any? { |e| e.path == "$.components[0].tags" }.should be_true
      warnings.any? { |e| e.path == "$.components[0].cryptoProperties" }.should be_true
      warnings.any? { |e| e.path == "$.components[0].authors" }.should be_true
      warnings.any? { |e| e.path == "$.definitions" }.should be_true
      warnings.map(&.message).all?(&.includes?("specVersion")).should be_true
    end

    it "reports a 1.5 field (lifecycles/annotations) under 1.4" do
      lc = CycloneDX::Lifecycle.new(phase: "build")
      md = CycloneDX::Metadata.new(lifecycles: [lc])
      ann = CycloneDX::Annotation.new(text: "note")
      bom = CycloneDX::BOM.new([] of CycloneDX::Component, "1.4", metadata: md, annotations: [ann])

      validator = CycloneDX::Validator.new
      validator.validate(bom).should be_true
      validator.warnings.any? { |e| e.path == "$.metadata.lifecycles" }.should be_true
      validator.warnings.any? { |e| e.path == "$.annotations" }.should be_true
    end

    # An enum value with no catch-all cannot be repaired, so it is a real error:
    # the emitted document would fail validation.
    it "errors on a component type that has no older equivalent" do
      comp = CycloneDX::Component.new(
        name: "key", version: "1.0", component_type: "cryptographic-asset")
      bom = CycloneDX::BOM.new([comp], "1.4")

      validator = CycloneDX::Validator.new
      validator.validate(bom).should be_false
      error = validator.errors.find!(&.path.== "$.components[0].type")
      error.message.should contain("cryptographic-asset")
      error.message.should contain("no older equivalent")
    end

    it "downgrades an enum value that does have a catch-all, and warns" do
      comp = CycloneDX::Component.new(name: "lib", version: "1.0",
        external_references: [CycloneDX::ExternalReference.new(
          ref_type: "rfc-9116", url: "https://x.example/.well-known/security.txt")])
      bom = CycloneDX::BOM.new([comp], "1.4")

      validator = CycloneDX::Validator.new
      validator.validate(bom).should be_true
      validator.warnings.any?(&.message.includes?("emitted as 'other'")).should be_true

      json = bom.to_json
      json.should contain(%("type":"other"))
      json.should_not contain("rfc-9116")
    end

    it "does NOT flag those fields when the declared version supports them" do
      comp = CycloneDX::Component.new(
        name: "lib", version: "1.0.0",
        tags: ["a"],
        crypto_properties: CycloneDX::CryptoProperties.new(asset_type: "algorithm")
      )
      bom = CycloneDX::BOM.new([comp], "1.6")
      validator = CycloneDX::Validator.new
      validator.validate(bom).should be_true
      validator.errors.should be_empty
    end

    it "does NOT flag the single component.author string under 1.4" do
      comp = CycloneDX::Component.new(name: "lib", version: "1.0.0", author: "Jane Doe")
      bom = CycloneDX::BOM.new([comp], "1.4")
      validator = CycloneDX::Validator.new
      validator.validate(bom).should be_true
    end
  end

  describe "(f) LicenseExpression bom-ref/acknowledgement gating (1.6+)" do
    it "strips bom-ref/acknowledgement from a LicenseExpression in 1.4 JSON" do
      json = expr_bom("1.4").to_json
      json.should contain(%("expression":"MIT OR Apache-2.0"))
      json.should_not contain(%("bom-ref":"expr-1"))
      json.should_not contain(%("acknowledgement"))
    end

    it "strips bom-ref/acknowledgement attributes from an <expression> in 1.4 XML" do
      xml = expr_bom("1.4").to_xml
      xml.should contain("MIT OR Apache-2.0")
      xml.should_not contain(%(bom-ref="expr-1"))
      xml.should_not contain("acknowledgement")
    end

    it "keeps bom-ref/acknowledgement on a LicenseExpression in 1.6 JSON" do
      json = expr_bom("1.6").to_json
      json.should contain(%("bom-ref":"expr-1"))
      json.should contain(%("acknowledgement":"concluded"))
    end

    it "reports validator violations that the filters actually strip (consistency)" do
      validator = CycloneDX::Validator.new
      validator.validate(expr_bom("1.4")).should be_true
      validator.warnings.any?(&.path.includes?("bom-ref")).should be_true
      validator.warnings.any?(&.path.includes?("acknowledgement")).should be_true
    end
  end

  describe "(e) service-level tags gating (1.6+)" do
    svc_bom = ->(version : String) do
      svc = CycloneDX::Service.new(name: "svc", bom_ref: "svc-1", tags: ["a", "b"])
      CycloneDX::BOM.new([] of CycloneDX::Component, version, services: [svc])
    end

    it "strips service tags below 1.6 (JSON and XML)" do
      %w[1.4 1.5].each do |v|
        svc_bom.call(v).to_json.should_not contain(%("tags"))
        svc_bom.call(v).to_xml.should_not contain("<tags>")
      end
    end

    it "keeps service tags at 1.6 (JSON and XML)" do
      svc_bom.call("1.6").to_json.should contain(%("tags"))
      svc_bom.call("1.6").to_xml.should contain("<tags>")
    end
  end

  describe "(g) vulnerability rating method gating (scoreSourceType)" do
    rating_bom = ->(version : String, scoring_method : String) do
      rating = CycloneDX::VulnerabilityRating.new(score: 7.5, severity: "high", method: scoring_method)
      vuln = CycloneDX::Vulnerability.new(id: "CVE-2024-1", bom_ref: "vuln-1", ratings: [rating])
      CycloneDX::BOM.new([] of CycloneDX::Component, version, vulnerabilities: [vuln])
    end

    it "downgrades a 1.5-only scoring method to 'other' under 1.4 (JSON and XML)" do
      # `CVSSv4` and `SSVC` joined scoreSourceType in 1.5; the enum designates
      # `other` as its catch-all, so the value is repairable rather than fatal.
      %w[CVSSv4 SSVC].each do |scoring_method|
        bom = rating_bom.call("1.4", scoring_method)
        bom.to_json.should contain(%("method":"other"))
        bom.to_json.should_not contain(scoring_method)
        bom.to_xml.should contain("<method>other</method>")
        bom.to_xml.should_not contain(scoring_method)
      end
    end

    it "warns rather than failing, since the downgrade keeps the output valid" do
      validator = CycloneDX::Validator.new
      validator.validate(rating_bom.call("1.4", "CVSSv4")).should be_true
      warning = validator.warnings.find!(&.path.ends_with?("ratings[0].method"))
      warning.message.should contain("CVSSv4")
      warning.message.should contain("emitted as 'other'")
    end

    it "keeps a 1.5-only scoring method from 1.5 on" do
      %w[1.5 1.6 1.7].each do |version|
        bom = rating_bom.call(version, "CVSSv4")
        bom.to_json.should contain(%("method":"CVSSv4"))
        bom.to_xml.should contain("<method>CVSSv4</method>")
        CycloneDX::Validator.new.validate(bom).should be_true
      end
    end

    it "leaves a scoring method that every version permits alone" do
      bom = rating_bom.call("1.4", "CVSSv31")
      bom.to_json.should contain(%("method":"CVSSv31"))
      bom.to_xml.should contain("<method>CVSSv31</method>")
    end
  end

  describe "(h) evidence identity field gating (identityFieldType)" do
    identity_bom = ->(version : String, field : String) do
      identity = CycloneDX::EvidenceIdentity.new(field: field, confidence: 0.9,
        methods: [CycloneDX::EvidenceMethod.new(technique: "manifest-analysis", confidence: 1.0)])
      comp = CycloneDX::Component.new(name: "lib", version: "1.0", bom_ref: "lib@1.0",
        evidence: CycloneDX::Evidence.new(identity: [identity]))
      CycloneDX::BOM.new([comp], version)
    end

    it "errors on a 1.6-only identity field under 1.5, which has no catch-all" do
      %w[omniborId swhid].each do |field|
        validator = CycloneDX::Validator.new
        validator.validate(identity_bom.call("1.5", field)).should be_false
        error = validator.errors.find!(&.path.ends_with?("identity.field"))
        error.message.should contain(field)
        error.message.should contain("no older equivalent")
      end
    end

    it "accepts a 1.6-only identity field from 1.6 on" do
      %w[1.6 1.7].each do |version|
        bom = identity_bom.call(version, "omniborId")
        CycloneDX::Validator.new.validate(bom).should be_true
        bom.to_json.should contain(%("field":"omniborId"))
        bom.to_xml.should contain("<field>omniborId</field>")
      end
    end

    it "does not flag an identity field under 1.4, where identity is stripped whole" do
      validator = CycloneDX::Validator.new
      bom = identity_bom.call("1.4", "omniborId")
      validator.validate(bom).should be_true
      bom.to_json.should_not contain("omniborId")
    end

    it "leaves the evidence <method> wrapper alone while gating <method> scores" do
      # `<method>` names both a scoreSourceType value holder and the evidence
      # identity method wrapper; the XML filter matches by element name, so the
      # wrapper must not be rewritten to the scoring catch-all.
      xml = identity_bom.call("1.4", "purl").to_xml
      xml.should_not contain(">other<")
    end
  end

  it "gates fields inside an annotator component in JSON" do
    # `authors` on a component is 1.6+; annotations themselves are 1.5+.
    annotator = CycloneDX::Annotator.new(component: CycloneDX::Component.new(
      name: "tool", component_type: "application",
      authors: [CycloneDX::OrganizationalContact.new(name: "a")]))
    note = CycloneDX::Annotation.new(subjects: ["tool"], annotator: annotator,
      timestamp: "2024-01-01T00:00:00Z", text: "t")
    bom = CycloneDX::BOM.new([] of CycloneDX::Component, "1.5", annotations: [note])
    JSON.parse(bom.to_json)["annotations"][0]["annotator"]["component"]["authors"]?.should be_nil
  end
end

describe CycloneDX::VersionGate do
  it "preserves nested violation paths and filters identically without diagnostics" do
    json = %({"components":[{"name":"a"},{"name":"b","tags":["old"]}]})
    found = [] of CycloneDX::VersionGate::Violation
    filtered = CycloneDX::VersionGate.filter_json_any(json, "1.5", found)
    found.map(&.path).should eq(["$.components[1]"])
    filtered.should eq(JSON.parse(%({"components":[{"name":"a"},{"name":"b"}]})))
    CycloneDX::VersionGate.filter_json_any(json, "1.5").should eq(filtered)
  end
end
