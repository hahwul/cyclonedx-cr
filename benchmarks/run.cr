require "../src/cyclonedx/validator"
require "../src/cyclonedx/version_gate"
require "digest/crc32"

# Measure the operation only. Keep the result live and verify it outside the loop.
private def measure(&)
  # A fixed amount of work lets external tools compare CPU time and peak RSS.
  if ARGV.includes?("--fixed")
    before = GC.stats.total_bytes
    start = Time.instant
    value = yield
    99.times { value = yield }
    elapsed = (Time.instant - start).total_nanoseconds
    allocated = GC.stats.total_bytes - before
    return {Digest::CRC32.checksum(value.to_s), elapsed / 100, allocated / 100}
  end

  value = yield
  count = 1
  loop do
    start = Time.instant
    count.times { value = yield }
    break if Time.instant - start >= 1.millisecond || count >= 65536
    count *= 2
  end

  times = [] of Float64
  allocations = [] of Float64
  5.times do
    before = GC.stats.total_bytes
    start = Time.instant
    count.times { value = yield }
    times << (Time.instant - start).total_nanoseconds / count
    allocations << (GC.stats.total_bytes - before) / count
  end
  {Digest::CRC32.checksum(value.to_s), times.sort![2], allocations.sort![2]}
end

private def run_case(op, fixture, size)
  if op.in?({"validate-1.4", "validate-1.5", "validate-1.6", "validate-1.7", "revalidate"})
    return run_batch_case(op, fixture, size)
  end

  if op.in?({"xml-chain", "xml-1.4", "xml-1.5", "xml-1.6", "xml-1.7"})
    return run_extended_case(op, fixture, size)
  end

  component = case fixture
              when "core"     then %({"type":"library","name":"app","version":"1"})
              when "hashes"   then %({"name":"app","hashes":[{"alg":"SHA-256","content":"example"},{"alg":"Streebog-256","content":"example"}]})
              when "fields"   then %({"type":"library","name":"app","tags":["one","two"],"authors":[{"name":"author"}]})
              when "evidence" then %({"name":"app","evidence":{"identity":[{"field":"name"},{"field":"purl"}]}})
              when "nested"   then %({"name":"app","components":[{"name":"lib","tags":["tag"],"properties":[]}]})
              else                 raise "Unknown fixture"
              end
  version = op == "audit" ? "1.4" : op
  source = %({"specVersion":"#{version}","components":[#{Array.new(size, component).join(",")}]})
  if op == "audit"
    measure do
      issues = [] of CycloneDX::VersionGate::Violation
      CycloneDX::VersionGate.filter_json_any(source, version, issues)
      issues.map { |item| {item.path, item.field} }
    end
  else
    measure { CycloneDX::VersionGate.filter_json(source, version) }
  end
end

private def run_extended_case(op, fixture, size)
  version = op.lchop("xml-")
  body = case fixture
         when "basic"      then "<name>example</name><version>1</version>"
         when "algorithms" then %(<hashes><hash alg="SHA-256">one</hash><hash alg="Streebog-256">two</hash></hashes>)
         when "authors"    then "<authors><author><name>A</name></author></authors><tags><tag>a</tag></tags>"
         when "identities" then "<evidence><identity><field>name</field></identity><identity><field>purl</field></identity></evidence>"
         when "children"   then %(<components><component type="library"><name>nested</name><tags><tag>a</tag></tags></component></components>)
         else                   raise "Unknown component"
         end
  items = Array.new(size) { |i| %(<component type="library" bom-ref="item#{i}">#{body}</component>) }
  input = "<bom><components>#{items.join("\n")}</components></bom>"
  if version == "chain"
    measure { CycloneDX::VersionGate.filter_xml(CycloneDX::VersionGate.filter_xml(input, "1.6"), "1.4") }
  else
    measure { CycloneDX::VersionGate.filter_xml(input, version) }
  end
end

private def run_batch_case(op, fixture, size)
  components = Array.new(size) do |i|
    ref = "ref-#{i}"
    case fixture
    when "minimal"      then CycloneDX::Component.new("app#{i}", "1", bom_ref: ref)
    when "labels"       then CycloneDX::Component.new("app#{i}", "1", bom_ref: ref, tags: ["api", "example"])
    when "repeated-ref" then CycloneDX::Component.new("app#{i}", "1", bom_ref: "ref-#{i//2}")
    when "packages"     then CycloneDX::Component.new("app#{i}", "1", bom_ref: ref, purl: "pkg:generic/app#{i}@1")
    when "hierarchy"    then CycloneDX::Component.new("app#{i}", "1", bom_ref: ref, components: [CycloneDX::Component.new("nested#{i}", "2", tags: ["label"])])
    else                     raise "Unknown fixture"
    end
  end
  version = op == "revalidate" ? "1.5" : op.lchop("validate-")
  bom = CycloneDX::BOM.new(components, version, serial_number: "urn:uuid:45a37b14-44cb-418f-8814-e253de34da07")
  validator = CycloneDX::Validator.new
  measure do
    validator.validate(bom) if op == "revalidate"
    valid = validator.validate(bom)
    {valid, validator.errors.map(&.to_s), validator.warnings.map(&.to_s)}
  end
end

# Read a subset or the entire case file on standard input.
STDIN.each_line do |line|
  next if line.empty? || line.starts_with?('#')
  fields = line.split('\t')
  crc, elapsed, allocated = run_case(fields[0], fields[1], fields[2].to_i)
  if expected = fields[3]?
    raise "Result changed for #{line} (got #{crc})" unless expected.to_u32 == crc
  end
  puts "#{fields[0]}\t#{fields[1]}\t#{fields[2]}\t#{crc}\t#{elapsed.round(2)}\t#{allocated.round(2)}"
  STDOUT.flush
end
