require "spec"
require "../../src/cyclonedx/validator"
require "../../src/cyclonedx/formulation"

describe CycloneDX::Validator do
  describe "#validate" do
    it "passes a valid BOM" do
      comp = CycloneDX::Component.new(name: "lib", version: "1.0.0")
      bom = CycloneDX::BOM.new([comp], "1.6")
      validator = CycloneDX::Validator.new
      validator.validate(bom).should be_true
      validator.errors.should be_empty
    end

    it "detects invalid component type" do
      comp = CycloneDX::Component.new(name: "lib", version: "1.0.0", component_type: "invalid-type")
      bom = CycloneDX::BOM.new([comp], "1.6")
      validator = CycloneDX::Validator.new
      validator.validate(bom).should be_false
      validator.errors.size.should eq(1)
      validator.errors[0].path.should eq("$.components[0].type")
      validator.errors[0].message.should contain("invalid type")
    end

    it "detects empty component name" do
      comp = CycloneDX::Component.new(name: "", version: "1.0.0")
      bom = CycloneDX::BOM.new([comp], "1.6")
      validator = CycloneDX::Validator.new
      validator.validate(bom).should be_false
      validator.errors.any? { |e| e.path == "$.components[0].name" }.should be_true
    end

    it "detects invalid vulnerability analysis state" do
      analysis = CycloneDX::VulnerabilityAnalysis.new(state: "bad_state")
      vuln = CycloneDX::Vulnerability.new(id: "CVE-2024-1", analysis: analysis)
      bom = CycloneDX::BOM.new([] of CycloneDX::Component, "1.6", vulnerabilities: [vuln])
      validator = CycloneDX::Validator.new
      validator.validate(bom).should be_false
      validator.errors.any?(&.path.includes?("analysis.state")).should be_true
    end

    it "detects invalid rating score" do
      rating = CycloneDX::VulnerabilityRating.new(score: 15.0)
      vuln = CycloneDX::Vulnerability.new(id: "CVE-2024-1", ratings: [rating])
      bom = CycloneDX::BOM.new([] of CycloneDX::Component, "1.6", vulnerabilities: [vuln])
      validator = CycloneDX::Validator.new
      validator.validate(bom).should be_false
      validator.errors.any?(&.path.includes?("score")).should be_true
    end

    it "reports non-finite JSON numbers instead of raising" do
      validator = CycloneDX::Validator.new
      {Float64::NAN, Float64::INFINITY, -Float64::INFINITY}.each do |score|
        rating = CycloneDX::VulnerabilityRating.new(score: score)
        vuln = CycloneDX::Vulnerability.new(id: "example", ratings: [rating])
        bom = CycloneDX::BOM.new([] of CycloneDX::Component, "1.6", vulnerabilities: [vuln])

        validator.validate(bom).should be_false
        validator.errors.map(&.path).should eq(["$.vulnerabilities[0].ratings[0].score", "$"])
        validator.errors.last.message.should contain("not allowed in JSON")
      end
      validator.validate(CycloneDX::BOM.new([] of CycloneDX::Component, "1.6")).should be_true
    end

    it "detects invalid composition aggregate" do
      comp = CycloneDX::Composition.new(aggregate: "totally_made_up")
      bom = CycloneDX::BOM.new([] of CycloneDX::Component, "1.6", compositions: [comp])
      validator = CycloneDX::Validator.new
      validator.validate(bom).should be_false
      validator.errors.any?(&.path.includes?("aggregate")).should be_true
    end

    it "detects invalid lifecycle phase" do
      lc = CycloneDX::Lifecycle.new(phase: "bad-phase")
      metadata = CycloneDX::Metadata.new(lifecycles: [lc])
      bom = CycloneDX::BOM.new([] of CycloneDX::Component, "1.6", metadata: metadata)
      validator = CycloneDX::Validator.new
      validator.validate(bom).should be_false
      validator.errors.any?(&.path.includes?("phase")).should be_true
    end

    it "validates nested sub-components" do
      sub = CycloneDX::Component.new(name: "sub", version: "1.0", component_type: "bad")
      parent = CycloneDX::Component.new(name: "parent", version: "1.0", components: [sub])
      bom = CycloneDX::BOM.new([parent], "1.6")
      validator = CycloneDX::Validator.new
      validator.validate(bom).should be_false
      validator.errors.any?(&.path.includes?("components[0]")).should be_true
    end

    it "validates the root component in metadata.component" do
      # The root component lives in metadata.component; an invalid type there
      # is schema-invalid and must be flagged just like a bom.components entry.
      root = CycloneDX::Component.new(name: "root", version: "1.0", component_type: "not-a-type")
      metadata = CycloneDX::Metadata.new(component: root)
      bom = CycloneDX::BOM.new([] of CycloneDX::Component, "1.6", metadata: metadata)
      validator = CycloneDX::Validator.new
      validator.validate(bom).should be_false
      validator.errors.any? { |e| e.path == "$.metadata.component.type" }.should be_true
    end

    it "passes a valid root component in metadata.component" do
      root = CycloneDX::Component.new(name: "root", version: "1.0", component_type: "application")
      metadata = CycloneDX::Metadata.new(component: root)
      bom = CycloneDX::BOM.new([] of CycloneDX::Component, "1.6", metadata: metadata)
      validator = CycloneDX::Validator.new
      validator.validate(bom).should be_true
      validator.errors.should be_empty
    end

    it "reports multiple errors" do
      comp = CycloneDX::Component.new(name: "", version: "", component_type: "bad")
      bom = CycloneDX::BOM.new([comp], "1.6")
      validator = CycloneDX::Validator.new
      validator.validate(bom).should be_false
      validator.errors.size.should be >= 3
    end

    it "detects invalid task type in formulation" do
      task = CycloneDX::Task.new(bom_ref: "task", uid: "task-1", name: "bad", task_types: ["build", "invalid_type"])
      wf = CycloneDX::Workflow.new(bom_ref: "workflow", uid: "wf-1", task_types: ["build"], tasks: [task])
      formula = CycloneDX::Formula.new(workflows: [wf])
      bom = CycloneDX::BOM.new([] of CycloneDX::Component, "1.6", formulation: [formula])
      validator = CycloneDX::Validator.new
      validator.validate(bom).should be_false
      validator.errors.any? { |e| e.path.includes?("taskTypes") && e.message.includes?("invalid_type") }.should be_true
    end

    it "passes valid task types" do
      task = CycloneDX::Task.new(bom_ref: "task", uid: "task-1", name: "ci", task_types: ["build", "test", "deploy"])
      wf = CycloneDX::Workflow.new(bom_ref: "workflow", uid: "wf-1", task_types: [] of String, tasks: [task])
      formula = CycloneDX::Formula.new(workflows: [wf])
      bom = CycloneDX::BOM.new([] of CycloneDX::Component, "1.6", formulation: [formula])
      validator = CycloneDX::Validator.new
      validator.validate(bom).should be_true
    end

    it "checks formulation fields required on both workflows and tasks" do
      task = CycloneDX::Task.new
      workflow = CycloneDX::Workflow.new(tasks: [task])
      formulation = [CycloneDX::Formula.new(workflows: [workflow])]
      validator = CycloneDX::Validator.new
      prefix = "$.formulation[0].workflows[0]"

      {"1.5", "1.6", "1.7"}.each do |version|
        bom = CycloneDX::BOM.new([] of CycloneDX::Component, version, formulation: formulation)
        validator.validate(bom).should be_false
        validator.errors.map(&.path).should eq([
          "#{prefix}.bom-ref", "#{prefix}.uid", "#{prefix}.taskTypes",
          "#{prefix}.tasks[0].bom-ref", "#{prefix}.tasks[0].uid", "#{prefix}.tasks[0].taskTypes",
        ])
      end

      old_bom = CycloneDX::BOM.new([] of CycloneDX::Component, "1.4", formulation: formulation)
      validator.validate(old_bom).should be_true
      validator.warnings.map(&.path).should eq(["$.formulation"])
    end

    it "checks task types declared directly on a workflow" do
      workflow = CycloneDX::Workflow.new(bom_ref: "workflow", uid: "uid", task_types: ["build", "unknown-type"])
      formulation = [CycloneDX::Formula.new(workflows: [workflow])]
      bom = CycloneDX::BOM.new([] of CycloneDX::Component, "1.6", formulation: formulation)
      validator = CycloneDX::Validator.new

      validator.validate(bom).should be_false
      validator.errors.map(&.path).should eq(["$.formulation[0].workflows[0].taskTypes[1]"])
    end

    it "validates nested sub-services" do
      sub = CycloneDX::Service.new(name: "")
      parent = CycloneDX::Service.new(name: "parent", services: [sub])
      bom = CycloneDX::BOM.new([] of CycloneDX::Component, "1.6", services: [parent])
      validator = CycloneDX::Validator.new
      validator.validate(bom).should be_false
      validator.errors.any? { |e| e.path == "$.services[0].services[0].name" }.should be_true
    end

    it "detects invalid affected version status" do
      ver = CycloneDX::AffectedVersion.new(version: "1.0.0", status: "bad_status")
      affect = CycloneDX::VulnerabilityAffect.new(ref: "lib@1.0.0", versions: [ver])
      vuln = CycloneDX::Vulnerability.new(id: "CVE-2024-1", affects: [affect])
      bom = CycloneDX::BOM.new([] of CycloneDX::Component, "1.6", vulnerabilities: [vuln])
      validator = CycloneDX::Validator.new
      validator.validate(bom).should be_false
      validator.errors.any? { |e| e.path.includes?("versions[0].status") && e.message.includes?("bad_status") }.should be_true
    end

    it "passes valid affected version status" do
      ver = CycloneDX::AffectedVersion.new(version: "1.0.0", status: "affected")
      affect = CycloneDX::VulnerabilityAffect.new(ref: "lib@1.0.0", versions: [ver])
      vuln = CycloneDX::Vulnerability.new(id: "CVE-2024-1", affects: [affect])
      # `affects[].ref` has to resolve to something in this BOM, so the affected
      # component has to actually be present.
      affected = CycloneDX::Component.new(name: "lib", version: "1.0.0", bom_ref: "lib@1.0.0")
      bom = CycloneDX::BOM.new([affected], "1.6", vulnerabilities: [vuln])
      validator = CycloneDX::Validator.new
      validator.validate(bom).should be_true
      validator.errors.should be_empty
    end

    it "requires exactly one selector for each affected version entry" do
      component = CycloneDX::Component.new(name: "lib", bom_ref: "lib")
      versions = [
        CycloneDX::AffectedVersion.new(status: "affected"),
        CycloneDX::AffectedVersion.new(version: "1.0", range: "vers:generic/>=1.0"),
        CycloneDX::AffectedVersion.new(version: "1.0"),
        CycloneDX::AffectedVersion.new(range: "vers:generic/>=1.0"),
      ]
      affect = CycloneDX::VulnerabilityAffect.new(ref: "lib", versions: versions)
      vulnerability = CycloneDX::Vulnerability.new(id: "example", affects: [affect])
      validator = CycloneDX::Validator.new

      {"1.4", "1.5", "1.6", "1.7"}.each do |version|
        bom = CycloneDX::BOM.new([component], version, vulnerabilities: [vulnerability])
        validator.validate(bom).should be_false
        validator.errors.map(&.path).should eq([
          "$.vulnerabilities[0].affects[0].versions[0]",
          "$.vulnerabilities[0].affects[0].versions[1]",
        ])
      end
    end

    it "detects a duplicate bom-ref anywhere in the document" do
      bom = CycloneDX::BOM.new([
        CycloneDX::Component.new(name: "a", version: "1", bom_ref: "dup"),
        CycloneDX::Component.new(name: "b", version: "1", bom_ref: "dup"),
      ], "1.6")
      validator = CycloneDX::Validator.new
      validator.validate(bom).should be_false
      validator.errors.any?(&.message.includes?("duplicate bom-ref 'dup'")).should be_true
    end

    it "detects a duplicate bom-ref across different kinds of object" do
      comp = CycloneDX::Component.new(name: "a", version: "1", bom_ref: "shared")
      svc = CycloneDX::Service.new(name: "svc", bom_ref: "shared")
      bom = CycloneDX::BOM.new([comp], "1.6", services: [svc])
      validator = CycloneDX::Validator.new
      validator.validate(bom).should be_false
      validator.errors.any?(&.message.includes?("duplicate bom-ref 'shared'")).should be_true
    end

    it "detects dangling dependency graph references" do
      bom = CycloneDX::BOM.new(
        [CycloneDX::Component.new(name: "a", version: "1", bom_ref: "a@1")], "1.6",
        dependencies: [CycloneDX::Dependency.new(ref: "a@1", depends_on: ["ghost@9"])])
      validator = CycloneDX::Validator.new
      validator.validate(bom).should be_false
      validator.errors.any?(&.message.includes?("unknown bom-ref 'ghost@9'")).should be_true
    end

    it "accepts a cross-BOM link as a reference" do
      bom = CycloneDX::BOM.new(
        [CycloneDX::Component.new(name: "a", version: "1", bom_ref: "a@1")], "1.6",
        dependencies: [CycloneDX::Dependency.new(ref: "a@1",
          depends_on: ["urn:cdx:f7b2c9de-0000-4000-8000-000000000000/1#other"])])
      CycloneDX::Validator.new.validate(bom).should be_true
    end

    it "rejects unresolved URNs that are not valid BOM-Link element references" do
      component = CycloneDX::Component.new(name: "lib", bom_ref: "lib")
      uuid = "f7b2c9de-0000-4000-8000-000000000000"
      references = [
        "urn:cdx:missing-uuid/1#item",
        "urn:cdx:#{uuid}/0#item",
        "urn:cdx:#{uuid}/1",
        "urn:cdx:#{uuid}/1#",
        "urn:cdx:#{uuid}/12#item",
      ]
      graph = [CycloneDX::Dependency.new(ref: "lib", depends_on: references)]
      bom = CycloneDX::BOM.new([component], "1.6", dependencies: graph)
      validator = CycloneDX::Validator.new

      validator.validate(bom).should be_false
      validator.errors.map(&.path).should eq((0..3).map { |i| "$.dependencies[0].dependsOn[#{i}]" })
      validator.errors.all?(&.message.includes?("invalid BOM-Link")).should be_true
    end

    it "detects a license with neither an id nor a name" do
      comp = CycloneDX::Component.new(name: "a", version: "1",
        licenses: [CycloneDX::License.new(url: "https://x.example")] of CycloneDX::License | CycloneDX::LicenseExpression)
      validator = CycloneDX::Validator.new
      validator.validate(CycloneDX::BOM.new([comp], "1.6")).should be_false
      validator.errors.any?(&.message.includes?("either an 'id' or a 'name'")).should be_true
    end

    it "detects a malformed metadata timestamp" do
      md = CycloneDX::Metadata.new(timestamp: "not-a-date")
      validator = CycloneDX::Validator.new
      validator.validate(CycloneDX::BOM.new([] of CycloneDX::Component, "1.6", metadata: md)).should be_false
      validator.errors.any?(&.path.== "$.metadata.timestamp").should be_true
    end

    it "accepts an RFC 3339 metadata timestamp" do
      md = CycloneDX::Metadata.new(timestamp: "2024-01-01T00:00:00Z")
      CycloneDX::Validator.new
        .validate(CycloneDX::BOM.new([] of CycloneDX::Component, "1.6", metadata: md)).should be_true
    end

    it "detects a malformed CPE and accepts well-formed ones" do
      bad = CycloneDX::Component.new(name: "a", version: "1", cpe: "nope")
      validator = CycloneDX::Validator.new
      validator.validate(CycloneDX::BOM.new([bad], "1.6")).should be_false
      validator.errors.any?(&.path.== "$.components[0].cpe").should be_true

      ["cpe:2.3:a:o:root:1.0.0:*:*:*:*:*:*:*", "cpe:/a:vendor:product:1.0"].each do |cpe|
        comp = CycloneDX::Component.new(name: "a", version: "1", cpe: cpe)
        CycloneDX::Validator.new.validate(CycloneDX::BOM.new([comp], "1.6")).should be_true
      end
    end

    it "detects an invalid component data type" do
      comp = CycloneDX::Component.new(name: "a", version: "1",
        data: [CycloneDX::ComponentData.new(data_type: "not-a-type", name: "d")])
      validator = CycloneDX::Validator.new
      validator.validate(CycloneDX::BOM.new([comp], "1.6")).should be_false
      validator.errors.any?(&.message.includes?("invalid data type 'not-a-type'")).should be_true
    end

    it "detects an invalid hash algorithm on a deserialized component" do
      # `from_json` bypasses the constructor guard, so the Validator must
      # still catch an out-of-enum algorithm.
      json = %q({
        "bomFormat":"CycloneDX","specVersion":"1.6","version":1,
        "serialNumber":"urn:uuid:test",
        "components":[{
          "type":"library","name":"lib","version":"1.0",
          "hashes":[{"alg":"SHA-999","content":"deadbeef"}]
        }]
      })
      bom = CycloneDX::BOM.from_json(json)
      validator = CycloneDX::Validator.new
      validator.validate(bom).should be_false
      validator.errors.any? { |e| e.path.includes?("hashes[0].alg") && e.message.includes?("SHA-999") }.should be_true
    end

    it "passes a valid hash algorithm" do
      hashes = [CycloneDX::Hash.new(algorithm: "SHA-512", content: "deadbeef" * 16)]
      comp = CycloneDX::Component.new(name: "lib", version: "1.0", hashes: hashes)
      bom = CycloneDX::BOM.new([comp], "1.6")
      validator = CycloneDX::Validator.new
      validator.validate(bom).should be_true
    end

    it "detects an invalid external reference type on a deserialized BOM" do
      json = %q({
        "bomFormat":"CycloneDX","specVersion":"1.6","version":1,
        "serialNumber":"urn:uuid:test",
        "components":[],
        "externalReferences":[{"type":"made-up","url":"https://example.com"}]
      })
      bom = CycloneDX::BOM.from_json(json)
      validator = CycloneDX::Validator.new
      validator.validate(bom).should be_false
      validator.errors.any? { |e| e.path.includes?("externalReferences[0].type") && e.message.includes?("made-up") }.should be_true
    end

    it "passes a valid external reference type" do
      ref = CycloneDX::ExternalReference.new(ref_type: "website", url: "https://example.com")
      comp = CycloneDX::Component.new(name: "lib", version: "1.0", external_references: [ref])
      bom = CycloneDX::BOM.new([comp], "1.6")
      validator = CycloneDX::Validator.new
      validator.validate(bom).should be_true
    end

    it "rejects a serial number that is not a urn:uuid URN" do
      # Every official schema constrains `serialNumber` to the full RFC 4122
      # URN, so a `urn:uuid:` prefix alone is not enough.
      ["urn:uuid:test", "urn:uuid:not-a-uuid", "12345678-1234-1234-1234-123456789abc"].each do |serial|
        bom = CycloneDX::BOM.new([] of CycloneDX::Component, "1.6", serial_number: serial)
        validator = CycloneDX::Validator.new
        validator.validate(bom).should be_false
        validator.errors.any?(&.path.== "$.serialNumber").should be_true
      end
    end

    it "rejects an upper-case serial number" do
      # The schema pattern is `[0-9a-f]`, not `[0-9a-fA-F]`.
      bom = CycloneDX::BOM.new([] of CycloneDX::Component, "1.6",
        serial_number: "urn:uuid:0F0F0F0F-0F0F-0F0F-0F0F-0F0F0F0F0F0F")
      CycloneDX::Validator.new.validate(bom).should be_false
    end

    it "accepts a well-formed serial number, including the generated one" do
      bom = CycloneDX::BOM.new([] of CycloneDX::Component, "1.6",
        serial_number: "urn:uuid:00000000-0000-0000-0000-000000000000")
      CycloneDX::Validator.new.validate(bom).should be_true
      CycloneDX::Validator.new
        .validate(CycloneDX::BOM.new([] of CycloneDX::Component, "1.6")).should be_true
    end

    it "detects a licenses array mixing an expression with a named license" do
      # `licenses` is a oneOf: either license entries or a single expression.
      licenses = [
        CycloneDX::License.new(id: "MIT"),
        CycloneDX::LicenseExpression.new(expression: "MIT OR Apache-2.0"),
      ] of CycloneDX::License | CycloneDX::LicenseExpression
      comp = CycloneDX::Component.new(name: "a", version: "1", licenses: licenses)
      validator = CycloneDX::Validator.new
      validator.validate(CycloneDX::BOM.new([comp], "1.6")).should be_false
      validator.errors.any?(&.message.includes?("must not mix")).should be_true
    end

    it "detects more than one license expression in a licenses array" do
      licenses = [
        CycloneDX::LicenseExpression.new(expression: "MIT OR Apache-2.0"),
        CycloneDX::LicenseExpression.new(expression: "BSD-3-Clause"),
      ] of CycloneDX::License | CycloneDX::LicenseExpression
      comp = CycloneDX::Component.new(name: "a", version: "1", licenses: licenses)
      validator = CycloneDX::Validator.new
      validator.validate(CycloneDX::BOM.new([comp], "1.6")).should be_false
      validator.errors.any?(&.message.includes?("more than one license expression")).should be_true
    end

    it "accepts mixed licenses and several expressions from 1.7" do
      # 1.7 `licenseChoice`: "A list of SPDX licenses and/or named licenses
      # and/or SPDX License Expression".
      licenses = [
        CycloneDX::License.new(id: "MIT"),
        CycloneDX::LicenseExpression.new(expression: "MIT OR Apache-2.0"),
        CycloneDX::LicenseExpression.new(expression: "BSD-3-Clause"),
      ] of CycloneDX::License | CycloneDX::LicenseExpression
      comp = CycloneDX::Component.new(name: "a", version: "1", licenses: licenses)
      validator = CycloneDX::Validator.new
      validator.validate(CycloneDX::BOM.new([comp], "1.7")).should be_true
    end

    it "accepts several named licenses, and a lone expression" do
      several = [
        CycloneDX::License.new(id: "MIT"), CycloneDX::License.new(id: "Apache-2.0"),
      ] of CycloneDX::License | CycloneDX::LicenseExpression
      lone = [
        CycloneDX::LicenseExpression.new(expression: "MIT OR Apache-2.0"),
      ] of CycloneDX::License | CycloneDX::LicenseExpression

      [several, lone].each do |licenses|
        comp = CycloneDX::Component.new(name: "a", version: "1", licenses: licenses)
        CycloneDX::Validator.new.validate(CycloneDX::BOM.new([comp], "1.6")).should be_true
      end
    end

    it "detects a lifecycle carrying both a phase and a name" do
      # lifecycleType is an xs:choice / oneOf: a predefined phase OR a custom
      # name, never both.
      lc = CycloneDX::Lifecycle.new(phase: "build", name: "custom", description: "d")
      md = CycloneDX::Metadata.new(lifecycles: [lc])
      validator = CycloneDX::Validator.new
      validator.validate(CycloneDX::BOM.new([] of CycloneDX::Component, "1.6", metadata: md)).should be_false
      validator.errors.any?(&.message.includes?("not both")).should be_true
    end

    it "accepts a lifecycle with only a phase, or only a name" do
      [CycloneDX::Lifecycle.new(phase: "build"),
       CycloneDX::Lifecycle.new(name: "custom", description: "d")].each do |lc|
        md = CycloneDX::Metadata.new(lifecycles: [lc])
        CycloneDX::Validator.new
          .validate(CycloneDX::BOM.new([] of CycloneDX::Component, "1.6", metadata: md)).should be_true
      end
    end

    it "requires each lifecycle to have a phase or name from 1.5" do
      lifecycles = [CycloneDX::Lifecycle.new, CycloneDX::Lifecycle.new(description: "Custom stage")]
      metadata = CycloneDX::Metadata.new(lifecycles: lifecycles)

      {"1.5", "1.6", "1.7"}.each do |version|
        validator = CycloneDX::Validator.new
        validator.validate(CycloneDX::BOM.new([] of CycloneDX::Component, version, metadata: metadata)).should be_false
        validator.errors.map(&.path).should eq(["$.metadata.lifecycles[0]", "$.metadata.lifecycles[1]"])
      end
    end

    it "warns about omitted lifecycles in 1.4 even when their content is invalid" do
      metadata = CycloneDX::Metadata.new(lifecycles: [CycloneDX::Lifecycle.new(phase: "bad-phase")])
      validator = CycloneDX::Validator.new

      validator.validate(CycloneDX::BOM.new([] of CycloneDX::Component, "1.4", metadata: metadata)).should be_true
      validator.warnings.map(&.path).should eq(["$.metadata.lifecycles"])
    end

    it "detects an invalid rating severity and scoring method" do
      rating = CycloneDX::VulnerabilityRating.new(severity: "SEVERE", method: "bogus-method")
      vuln = CycloneDX::Vulnerability.new(id: "CVE-2024-1", ratings: [rating])
      bom = CycloneDX::BOM.new([] of CycloneDX::Component, "1.6", vulnerabilities: [vuln])
      validator = CycloneDX::Validator.new
      validator.validate(bom).should be_false
      validator.errors.any?(&.path.ends_with?("severity")).should be_true
      validator.errors.any?(&.path.ends_with?("method")).should be_true
    end

    it "passes a valid rating severity and scoring method" do
      rating = CycloneDX::VulnerabilityRating.new(score: 7.5, severity: "high", method: "CVSSv4")
      vuln = CycloneDX::Vulnerability.new(id: "CVE-2024-1", ratings: [rating])
      bom = CycloneDX::BOM.new([] of CycloneDX::Component, "1.6", vulnerabilities: [vuln])
      CycloneDX::Validator.new.validate(bom).should be_true
    end

    it "detects an invalid evidence identity field and technique" do
      identity = CycloneDX::EvidenceIdentity.new(field: "not-a-field",
        methods: [CycloneDX::EvidenceMethod.new(technique: "guesswork")])
      comp = CycloneDX::Component.new(name: "a", version: "1",
        evidence: CycloneDX::Evidence.new(identity: [identity]))
      validator = CycloneDX::Validator.new
      validator.validate(CycloneDX::BOM.new([comp], "1.6")).should be_false
      validator.errors.any?(&.path.== "$.components[0].evidence.identity[0].field").should be_true
      validator.errors.any?(&.path.== "$.components[0].evidence.identity[0].methods[0].technique").should be_true
    end

    it "passes a valid evidence identity" do
      identity = CycloneDX::EvidenceIdentity.new(field: "purl",
        methods: [CycloneDX::EvidenceMethod.new(technique: "manifest-analysis", confidence: 1.0)])
      comp = CycloneDX::Component.new(name: "a", version: "1",
        evidence: CycloneDX::Evidence.new(identity: [identity]))
      CycloneDX::Validator.new.validate(CycloneDX::BOM.new([comp], "1.6")).should be_true
    end

    it "reports missing fields and out-of-range confidence in emitted identity evidence" do
      methods = [
        CycloneDX::EvidenceMethod.new(technique: "binary-analysis"),
        CycloneDX::EvidenceMethod.new(technique: "manifest-analysis", confidence: -0.1),
      ]
      identity = CycloneDX::EvidenceIdentity.new(confidence: 1.1, methods: methods)
      component = CycloneDX::Component.new(name: "lib", evidence: CycloneDX::Evidence.new(identity: [identity]))
      validator = CycloneDX::Validator.new

      {"1.5" => "", "1.6" => "[0]", "1.7" => "[0]"}.each do |version, index|
        validator.validate(CycloneDX::BOM.new([component], version)).should be_false
        path = "$.components[0].evidence.identity#{index}"
        validator.errors.map(&.path).should eq([
          "#{path}.field", "#{path}.confidence", "#{path}.methods[0].confidence", "#{path}.methods[1].confidence",
        ])
      end
    end

    it "reports only downgrade warnings for identities that the gate removes" do
      identities = [
        CycloneDX::EvidenceIdentity.new(field: "name", confidence: 0.0),
        CycloneDX::EvidenceIdentity.new(field: "bogus"),
        CycloneDX::EvidenceIdentity.new(field: "omniborId"),
      ]
      component = CycloneDX::Component.new(name: "lib", evidence: CycloneDX::Evidence.new(identity: identities))
      {"1.4", "1.5"}.each do |version|
        validator = CycloneDX::Validator.new
        validator.validate(CycloneDX::BOM.new([component], version)).should be_true
        validator.warnings.map(&.path).should eq(["$.components[0].evidence.identity"])
      end
    end

    it "accepts a parsed BOM without a serial number" do
      # serialNumber is optional in every version.
      bom = CycloneDX::BOM.from_json(%({"bomFormat":"CycloneDX","specVersion":"1.6","version":1}))
      CycloneDX::Validator.new.validate(bom).should be_true
    end

    it "rejects a BOM version below 1 from 1.5 on" do
      # `xs:positiveInteger` from 1.5, `minimum: 1` in the 1.7 JSON schema; 1.4
      # types it `xs:integer`.
      {"1.4" => true, "1.5" => false, "1.7" => false}.each do |spec_version, ok|
        bom = CycloneDX::BOM.from_json(%({"bomFormat":"CycloneDX","specVersion":"#{spec_version}","version":0}))
        validator = CycloneDX::Validator.new
        validator.validate(bom).should eq(ok)
        validator.errors.any?(&.path.== "$.version").should eq(!ok)
      end
    end

    it "checks fixed digest widths against the algorithm even for schema-sized hex strings" do
      {"MD5" => 32, "SHA-1" => 40, "SHA-256" => 64, "SHA3-384" => 96,
       "BLAKE2b-512" => 128, "Streebog-256" => 64}.each do |algorithm, width|
        valid = CycloneDX::Hash.new(algorithm, "a" * width)
        wrong = CycloneDX::Hash.new(algorithm, "f" * (width == 32 ? 64 : 32))
        comp = CycloneDX::Component.new(name: "lib", version: "1", hashes: [valid, wrong])
        validator = CycloneDX::Validator.new
        validator.validate(CycloneDX::BOM.new([comp], "1.7")).should be_false
        validator.errors.map(&.path).should eq(["$.components[0].hashes[1].content"])
        validator.errors.first.message.should contain(width.to_s)
      end
    end

    it "rejects hash content that is not a hex digest" do
      ok = CycloneDX::Hash.new("SHA-1", "a" * 40)
      bad = CycloneDX::Hash.new("SHA-256", "not-hex")
      comp = CycloneDX::Component.new(name: "a", version: "1", hashes: [ok, bad])
      validator = CycloneDX::Validator.new
      validator.validate(CycloneDX::BOM.new([comp], "1.6")).should be_false
      validator.errors.map(&.path).should eq(["$.components[0].hashes[1].content"])
    end

    it "accepts only timestamps valid as both RFC 3339 and xs:dateTime" do
      {
        "2020-01-01T00:00:00Z"          => true,
        "2020-01-01T23:59:59.123+14:00" => true,
        "2020-01-01T00:00:00-05:30"     => true,
        "2020-01-01 00:00:00Z"          => false, # xs:dateTime needs 'T'
        "2020-01-01t00:00:00z"          => false, # and upper case
        "2020-01-01T24:00:00Z"          => false, # RFC 3339 hours are 00-23
        "2020-01-01T00:00:00+25:00"     => false,
        "2020-01-01T00:00:00+14:30"     => false, # beyond xs:dateTime's ±14:00
        "2020-01-01T00:00:00"           => false, # RFC 3339 needs an offset
        "2020-02-30T00:00:00Z"          => false,
      }.each do |timestamp, ok|
        metadata = CycloneDX::Metadata.new(timestamp: timestamp)
        note = CycloneDX::Annotation.new(subjects: [] of String, text: "x", timestamp: timestamp,
          annotator: CycloneDX::Annotator.new(organization: CycloneDX::OrganizationalEntity.new(name: "o")))
        bom = CycloneDX::BOM.new([] of CycloneDX::Component, "1.6", metadata: metadata, annotations: [note])
        validator = CycloneDX::Validator.new
        validator.validate(bom).should eq(ok), "#{timestamp}: #{validator.errors.map(&.to_s)}"
        validator.errors.map(&.path).should eq(ok ? [] of String : ["$.metadata.timestamp", "$.annotations[0].timestamp"])
      end
    end

    it "accepts a timestamp with more fraction digits than Crystal parses" do
      metadata = CycloneDX::Metadata.new(timestamp: "2020-01-01T00:00:00.1234567891234Z")
      CycloneDX::Validator.new.validate(CycloneDX::BOM.new([] of CycloneDX::Component, "1.6", metadata: metadata)).should be_true
    end

    it "ignores annotations and tool objects at 1.4, where the gate strips them" do
      note = CycloneDX::Annotation.new(subjects: [] of String, text: "x", timestamp: "yesterday",
        annotator: CycloneDX::Annotator.new(organization: CycloneDX::OrganizationalEntity.new(name: "o")))
      metadata = CycloneDX::Metadata.new(tool_components: [CycloneDX::Component.new(name: "")])
      validator = CycloneDX::Validator.new
      validator.validate(CycloneDX::BOM.new([] of CycloneDX::Component, "1.4", metadata: metadata, annotations: [note])).should be_true
      validator.warnings.should_not be_empty
    end

    it "validates the external references of services" do
      ref = CycloneDX::ExternalReference.new(ref_type: "website", url: "https://example.com",
        hashes: [CycloneDX::Hash.new("SHA-256", "zz")])
      svc = CycloneDX::Service.new(name: "s", external_references: [ref])
      validator = CycloneDX::Validator.new
      validator.validate(CycloneDX::BOM.new([] of CycloneDX::Component, "1.6", services: [svc])).should be_false
      validator.errors.map(&.path).should eq(["$.services[0].externalReferences[0].hashes[0].content"])
    end

    it "requires annotation subjects, an annotator, a timestamp and text" do
      notes = [CycloneDX::Annotation.new]
      validator = CycloneDX::Validator.new
      {"1.5", "1.6", "1.7"}.each do |version|
        bom = CycloneDX::BOM.new([] of CycloneDX::Component, version, annotations: notes)
        validator.validate(bom).should be_false
        validator.errors.map(&.path).sort.should eq(%w[annotator subjects text timestamp].map { |field| "$.annotations[0].#{field}" })
      end
    end

    it "requires exactly one kind of annotator" do
      actors = [
        CycloneDX::Annotator.new,
        CycloneDX::Annotator.new(
          organization: CycloneDX::OrganizationalEntity.new(name: "team"),
          individual: CycloneDX::OrganizationalContact.new(name: "reviewer")),
      ]
      notes = actors.map do |actor|
        CycloneDX::Annotation.new(subjects: [] of String, annotator: actor,
          timestamp: "2024-01-01T00:00:00Z", text: "Reviewed")
      end
      bom = CycloneDX::BOM.new([] of CycloneDX::Component, "1.6", annotations: notes)
      validator = CycloneDX::Validator.new

      validator.validate(bom).should be_false
      validator.errors.map(&.path).should eq(["$.annotations[0].annotator", "$.annotations[1].annotator"])
    end

    it "reports invalid UTF-8 instead of raising" do
      bad = String.new(Bytes[0xff, 0xfe])
      bom = CycloneDX::BOM.from_json(%({"bomFormat":"CycloneDX","specVersion":"1.6","serialNumber":"#{bad}",
        "metadata":{"timestamp":"#{bad}"},"components":[{"type":"library","name":"#{bad}","cpe":"#{bad}",
        "hashes":[{"alg":"MD5","content":"#{bad}"}]}]}))
      validator = CycloneDX::Validator.new
      validator.validate(bom).should be_false
      validator.errors.map(&.path).sort!.should eq([
        "$", "$.components[0].cpe", "$.components[0].hashes[0].content",
        "$.metadata.timestamp", "$.serialNumber",
      ])
    end

    it "validates components and services wherever they appear" do
      bad = CycloneDX::Component.new(name: "", version: "1")
      bad_svc = CycloneDX::Service.new(name: "")
      pedigree = CycloneDX::Pedigree.new(ancestors: [bad], descendants: [bad], variants: [bad])
      comp = CycloneDX::Component.new(name: "a", version: "1", pedigree: pedigree)
      metadata = CycloneDX::Metadata.new(tool_components: [bad], tool_services: [bad_svc])
      vuln = CycloneDX::Vulnerability.new(id: "CVE-1", tool_components: [bad], tool_services: [bad_svc])
      note = CycloneDX::Annotation.new(subjects: [] of String, text: "x", timestamp: "2024-01-01T00:00:00Z",
        annotator: CycloneDX::Annotator.new(component: bad))
      bom = CycloneDX::BOM.new([comp], "1.6", metadata: metadata, vulnerabilities: [vuln], annotations: [note])
      validator = CycloneDX::Validator.new
      validator.validate(bom).should be_false
      validator.errors.map(&.path).sort!.should eq([
        "$.annotations[0].annotator.component.name",
        "$.components[0].pedigree.ancestors[0].name",
        "$.components[0].pedigree.descendants[0].name",
        "$.components[0].pedigree.variants[0].name",
        "$.metadata.tools.components[0].name",
        "$.metadata.tools.services[0].name",
        "$.vulnerabilities[0].tools.components[0].name",
        "$.vulnerabilities[0].tools.services[0].name",
      ])
    end

    it "formats error messages with to_s" do
      comp = CycloneDX::Component.new(name: "", version: "1.0")
      bom = CycloneDX::BOM.new([comp], "1.6")
      validator = CycloneDX::Validator.new
      validator.validate(bom)
      validator.errors[0].to_s.should contain("$.components[0]")
    end
  end
end
