# helm test: pages answer through the Service, the site is installed and up to date.
require "/scripts/chart"
require "net/http"
require "uri"

$bad = 0
def check(what, ok, more = nil)
  Chart.say("#{ok ? 'ok    ' : 'FAILED '}#{what}#{" (#{more})" if more}")
  $bad += 1 unless ok
end

PUBLIC = URI(ENV.fetch("CHART_URL"))
def get(path)
  r = Net::HTTP::Get.new(path, "Host" => PUBLIC.host, "X-Forwarded-Proto" => PUBLIC.scheme)
  Net::HTTP.start(ENV.fetch("TEST_HOST"), ENV.fetch("TEST_PORT").to_i, read_timeout: 60) { |h| h.request(r) }
end

r = get("/login")
check("sign-in page", r.code == "200" && r.body.include?('type="password"'), r.code)
css = r.body.to_s[%r{href="(?:https?://[^/"]+)?(/assets/[^"]+\.css)"}, 1]
check("page assets", css && get(css).code == "200", css)
r = get("/health_checks/web")
check("web server and database", r.code == "200", r.code)
r = get("/api/v3")
check("API", r.code == "200" || r.code == "401", r.code)
%w[/admin /my/account /users].each { |p| c = get(p).code; check("closed: #{p}", %w[302 401 403].include?(c), c) }
if ENV["OPENPROJECT_COLLABORATIVE__EDITING__HOCUSPOCUS__URL"]
  c = Net::HTTP.get_response(ENV.fetch("TEST_HOST") + "-collaboration", "/", 1234).code
  check("server for writing together", c == "200", c)
end
check("the site is installed", Chart.installed?)
check("the database fits this version", !Chart.closed?, Chart::VERSION)
exit($bad.zero? ? 0 : 1)
