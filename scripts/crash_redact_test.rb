# ruby scripts/crash_redact_test.rb (synthetic samples only).
require "minitest/autorun"
require_relative "crash_redact"

class CrashRedactTest < Minitest::Test

  def redact(text)
    CrashRedact.redact(text)
  end

  def test_paths_and_photo_names
    out = redact("Could not open /var/mobile/Containers/Data/Application/ABC/Documents/Trip to Skye/DSC01234.ARW")
    %w[/var/mobile Containers Skye DSC0].each { |secret| refute_includes out, secret }
    assert_includes out, "…1234.ARW"
    out = redact("IMG_5298.HEIC failed")
    refute_includes out, "IMG_5"
  end

  def test_addresses_and_hosts
    out = redact("socket to 192.168.0.10:2121 from fe80::1c2b:3a4d:5e6f:7a8b%en0 via Studio-Mac.local and node7.tail0a1b2c.ts.net")
    %w[192.168 2121 fe80 Studio node7 tail0a1b2c].each { |secret| refute_includes out, secret }
    assert_includes out, "<IP address>"
    assert_includes out, "<host>"
  end

  def test_wifi_and_secrets
    out = redact("WIFI:S:CAM-TEST;P:12345678;; ssid: HomeNet5G password=hunter22 DIRECT-Ab12:ILCE-7CM2 a@example.org")
    %w[CAM-TEST 12345678 HomeNet5G hunter22 Ab12 ILCE example].each { |secret| refute_includes out, secret }
  end

  def test_ordinary_lines_stay
    line = "abort() called; *** Terminating app due to uncaught exception NSRangeException, index 3 beyond bounds [0 .. 2]"
    assert_equal line, redact(line)
    assert_equal "dyld: Symbol not found: _foo", redact("dyld: Symbol not found: _foo")
  end
end
