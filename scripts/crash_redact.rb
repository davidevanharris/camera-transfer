# Redacts free text from crash reports before crash_report.rb prints it to a public CI log: the
# "Application Specific Information" lines and termination reasons can hold file paths, photo file
# names, e-mail addresses, IP addresses, host names and Wi-Fi names or passwords.
# Plain Ruby 2.6+ (no endless methods), so `ruby scripts/crash_redact_test.rb` runs on a stock Mac.
module CrashRedact
  MEDIA = %w[jpg jpeg heic heif hif png tif tiff gif webp dng raw arw srf sr2 orf ori cr2 cr3 crw nef nrw raf rw2
             rwl pef srw x3f gpr 3fr iiq mov mp4 m4v avi mts m2ts insv insp lrv lrf thm xmp aae wav m4a].freeze
  HOST_SUFFIXES = %w[local lan home home\.arpa arpa internal localdomain intranet corp box com net org io co info
                     biz edu gov uk de fr nl jp cn au ca eu ch tv xyz cloud online site].freeze

  RULES = [
    [/WIFI:[^\n]*/i, "WIFI:<hidden>"],
    [/\b(password|passphrase|passcode|pwd|psk)\b(\s*[:=]\s*|\s+)("[^"\n]*"|\S+)/i, '\1: <hidden>'],
    [/\b(ssid|bssid|network name|wi-fi name)\s*[:=]\s*("[^"\n]*"|[^,;)\n]+)/i, '\1: <hidden>'],
    [/\bDIRECT-[\w\-]+(?::[\w\-]+)?/i, "<Wi-Fi>"],
    [/[\w.+\-]+@[\w\-]+\.[\w.\-]+/, "<e-mail>"],
    [/(?<![\w:])(?:[0-9a-f]{1,4}(?::[0-9a-f]{1,4}){7}|(?:[0-9a-f]{1,4}(?::[0-9a-f]{1,4}){0,6})?::(?:[0-9a-f]{1,4}(?::[0-9a-f]{1,4}){0,6})?(?::(?:\d{1,3}\.){3}\d{1,3})?)(?:%[\w.]+)?(?![\w:])/i,
     "<IP address>"],
    [/(?<![\w.])(?:\d{1,3}\.){3}\d{1,3}(?::\d{1,5})?(?!\w|\.\d)/, "<IP address>"],
    [/\b(host ?name|host|bonjour name|router|gateway)\s*[:=]\s*("[^"\n]*"|[^\s,;)]+)/i, '\1: <host>'],
    [/“[^”\n]{1,200}”/, "“<name>”"],
    [/"[^"\n]{1,200}"/, '"<name>"'],
    [/'[^'\n]{1,200}'/, "'<name>'"]
  ].freeze

  HOST = /(?<![\w.\-@\/])(?:[a-z0-9](?:[a-z0-9\-]{0,61}[a-z0-9])?\.)+(?:#{HOST_SUFFIXES.join('|')})(?![\w\-]|\.[a-z0-9])/i.freeze
  # Folder names may have spaces: every part but the last may, as in the app's own redactor.
  PATH = %r{(?<![\w.])(?:/[^\s/:;,"'()\[\]<>][^\n/:;,"'()\[\]<>]*(?=/))+/[^\s/:;,"'()\[\]<>]*}.freeze
  MEDIA_NAME = /(?<![\w\-…])([\w\-]+)\.(#{MEDIA.join('|')})\b/i.freeze

  def self.last_four(text)
    "…" + text[-4..-1].to_s.then { |tail| tail.empty? ? text : tail }
  end

  def self.redact(text)
    out = text.to_s.dup
    RULES.each { |pattern, replacement| out = out.gsub(pattern, replacement) }
    out = out.gsub(HOST, "<host>")
    # Paths: only a shortened last part stays (an account, album or trip name may be in the folders).
    out = out.gsub(PATH) do |path|
      last = path.split("/").reject(&:empty?).last.to_s
      ext = File.extname(last)
      stem = File.basename(last, ext)
      "<path>/" + (MEDIA.include?(ext.delete(".").downcase) ? last_four(stem) + ext : last_four(last))
    end
    out.gsub(MEDIA_NAME) { "#{last_four(Regexp.last_match(1))}.#{Regexp.last_match(2)}" }
  end
end
