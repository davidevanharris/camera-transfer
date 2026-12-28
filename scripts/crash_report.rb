# Prints the newest TestFlight crash reports for this app, reduced to what explains a crash:
# exception, termination reason and the crashed thread's frames. Nothing about the device,
# its owner or its system is printed (this log is public).
require "json"
require "net/http"
require "openssl"
require "base64"
require_relative "crash_redact"

def b64(data) = Base64.urlsafe_encode64(data, padding: false)

def token
  key = OpenSSL::PKey::EC.new(ENV.fetch("ASC_KEY_P8"))
  header = { alg: "ES256", kid: ENV.fetch("ASC_KEY_ID").strip, typ: "JWT" }
  now = Time.now.to_i
  claims = { iss: ENV.fetch("ASC_ISSUER_ID").strip, iat: now, exp: now + 600, aud: "appstoreconnect-v1" }
  input = "#{b64(header.to_json)}.#{b64(claims.to_json)}"
  der = key.sign(OpenSSL::Digest.new("SHA256"), input)
  r, s = OpenSSL::ASN1.decode(der).value.map { |n| n.value.to_s(2).rjust(32, "\x00".b)[-32, 32] }
  "#{input}.#{b64(r + s)}"
end

def get(path)
  uri = URI("https://api.appstoreconnect.apple.com#{path}")
  request = Net::HTTP::Get.new(uri)
  request["Authorization"] = "Bearer #{token}"
  response = Net::HTTP.start(uri.host, uri.port, use_ssl: true) { |http| http.request(request) }
  unless response.is_a?(Net::HTTPSuccess)
    puts "request failed: #{path.split('?').first} -> #{response.code}"
    return nil
  end
  JSON.parse(response.body)
end

def print_ips(text)
  parts = text.split("\n", 2)
  body = JSON.parse(parts[1]) rescue nil
  return false unless body
  exception = body["exception"] || {}
  puts "exception: #{exception['type']} #{exception['signal']} #{exception['subtype']}"
  termination = body["termination"] || {}
  reasons = CrashRedact.redact((termination['reasons'] || []).join(' | '))
  puts "termination: #{termination['namespace']} #{termination['indicator']} #{reasons}"
  # Free text from the app or the system: may hold paths, file names, addresses or network names.
  (body["asi"] || {}).each_value { |lines| Array(lines).each { |line| puts "info: #{CrashRedact.redact(line.to_s)[0, 400]}" } }
  images = (body["usedImages"] || []).map { |image| image["name"] }
  threads = body["threads"] || []
  index = body["faultingThread"] || threads.index { |thread| thread["triggered"] } || 0
  puts "crashed thread #{index} (queue: #{threads.dig(index, 'queue')})"
  (threads.dig(index, "frames") || []).first(40).each_with_index do |frame, i|
    puts format("%2d %-28s %s + %s", i, images[frame["imageIndex"]].to_s[0, 28], frame["symbol"] || "0x#{frame['imageOffset'].to_i.to_s(16)}", frame["symbolLocation"])
  end
  last = body["lastExceptionBacktrace"]
  if last
    puts "last exception backtrace"
    last.first(30).each_with_index do |frame, i|
      puts format("%2d %-28s %s", i, images[frame["imageIndex"]].to_s[0, 28], frame["symbol"] || "0x#{frame['imageOffset'].to_i.to_s(16)}")
    end
  end
  true
end

def print_text(text)
  keep = false
  redact_kept = false
  text.each_line do |line|
    if line =~ /^(Exception Type|Exception Subtype|Exception Codes|Termination Reason|Triggered by Thread|Application Specific Information)/
      puts CrashRedact.redact(line.rstrip)[0, 300]
      keep = line.start_with?("Application Specific Information")
      redact_kept = keep
    elsif line =~ /^Thread \d+.*Crashed/ || line.start_with?("Last Exception Backtrace")
      puts line.rstrip
      keep = true
      redact_kept = false
    elsif line.strip.empty?
      keep = false
    elsif keep
      # Application Specific Information is free text; frames are symbols and offsets.
      shown = redact_kept ? CrashRedact.redact(line.rstrip) : line.rstrip
      puts shown[0, 300]
    end
  end
end

bundle = ENV.fetch("APP_BUNDLE_ID")
apps = get("/v1/apps?filter[bundleId]=#{bundle}&fields[apps]=bundleId")
app = apps && apps["data"].find { |entry| entry.dig("attributes", "bundleId") == bundle }
abort "app not found" unless app
limit = (ENV["CRASH_LIMIT"] || "5").to_i.clamp(1, 20)
list = get("/v1/apps/#{app['id']}/betaFeedbackCrashSubmissions?sort=-createdDate&limit=#{limit}&fields[betaFeedbackCrashSubmissions]=createdDate,appPlatform")
abort "no access to crash submissions" unless list
puts "crash submissions found: #{list['data'].length}"
list["data"].each do |entry|
  puts "=" * 60
  puts "submitted: #{entry.dig('attributes', 'createdDate')}"
  log = get("/v1/betaFeedbackCrashSubmissions/#{entry['id']}/crashLog")
  text = log && log.dig("data", "attributes", "logText")
  if text.nil? || text.empty?
    puts "no crash log text"
    next
  end
  print_ips(text) || print_text(text)
end
