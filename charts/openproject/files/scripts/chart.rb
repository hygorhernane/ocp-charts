# Shared helpers: plain Ruby, so waiting and the gate do not load all of OpenProject.
require "json"

module Chart
  DATA = "/var/openproject/assets"
  CODE = ENV.fetch("CHART_CODE")
  VERSION = File.read("/app/lib/open_project/version.rb").scan(/^\s+(?:MAJOR|MINOR|PATCH) = (\d+)/).flatten.join(".")
  # RUNNING: the setup Job changes the database; web pods answer 503 (config.ru) and new pods wait.
  # INSTALLING: the first install has not ended; it names the database. STATE: the images that fit the database.
  RUNNING, INSTALLING, STATE = %w[running installing state.json].map { |n| "#{DATA}/.chart-#{n}" }

  module_function

  def say(text) = $stderr.puts("#{Time.now.utc.strftime('%H:%M:%S')} #{text}")

  def state
    JSON.parse(File.read(STATE))
  rescue SystemCallError, JSON::ParserError
    { "version" => "0", "fits" => [] }
  end

  def closed? = File.exist?(RUNNING) || !state["fits"].include?(CODE)

  def older?(version) = Gem::Version.new(VERSION) < Gem::Version.new(version)

  def write(path, text)
    File.open("#{path}.new", "w") { |f| f.write(text); f.fsync }
    File.rename("#{path}.new", path)
  end

  def query(sql)
    require "pg"
    c = PG.connect(connect_timeout: 5)   # settings: the PG* variables
    c.exec(sql).values
  ensure
    c&.close
  end

  def tables = query("SELECT count(*) FROM pg_tables WHERE schemaname = 'public'")[0][0].to_i

  def installed?
    return false if query("SELECT to_regclass('public.users') IS NOT NULL")[0][0] == "f"

    query("SELECT count(*) FROM users WHERE type = 'User' AND admin")[0][0].to_i.positive?
  end
end
