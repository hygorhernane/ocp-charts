# OpenProject behind a gate: only an image that fits the database may work with it.
require "/scripts/chart"

class Gate
  PAGE = <<~HTML.freeze
    <!DOCTYPE html><html lang="en"><meta charset="utf-8"><meta http-equiv="refresh" content="15"><title>Maintenance</title>
    <body style="font:1.1rem system-ui,sans-serif;margin:15vh auto;max-width:32rem;padding:0 1rem"><h1>This site is being updated</h1>
    <p>It will be back in a few minutes. This page reloads by itself.</p></body></html>
  HTML

  def initialize(app)
    @app = app
    @seen = 0
    @closed = true
  end

  def closed?
    now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    @seen, @closed = now, Chart.closed? if now - @seen > 1
    @closed
  end

  def call(env)
    case env["PATH_INFO"]
    when "/chart-health" then return [200, { "content-type" => "text/plain" }, ["ok\n"]]
    when "/chart-ready"   # during an update the pod stays in the Service, to show the page above
      return [200, { "content-type" => "text/plain" }, ["closed\n"]] if closed?

      env = env.merge("PATH_INFO" => "/health_checks/default")
    else
      return [503, { "content-type" => "text/html; charset=utf-8", "retry-after" => "30", "cache-control" => "no-store" }, [PAGE]] if closed?
    end
    @app.call(env)
  end
end

use Gate
run Array(Rack::Builder.parse_file("/app/config.ru")).first   # Rack 2 answers [app, options], Rack 3 only the app
