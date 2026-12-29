# Install on an empty database, update when the image is newer.
require "/scripts/chart"
include Chart

$stopping = false
%w[TERM INT].each { |s| trap(s) { $stopping = true } }

def fail!(text)
  say(text)
  exit 1
end

def run(*cmd, **more) = system(*cmd, chdir: "/app", in: File::NULL, **more)

def pending? = !run({ "DISABLE_DATABASE_ENVIRONMENT_CHECK" => "1" }, "bundle", "exec", "rake", "db:abort_if_pending_migrations", out: File::NULL)

lock = File.open("#{DATA}/.chart-setup.lock", "w")   # a Job of an earlier helm upgrade may still work
unless lock.flock(File::LOCK_EX | File::LOCK_NB)
  say("waiting for another setup Job")
  lock.flock(File::LOCK_EX)
end
tries = 0
begin
  count = tables
rescue StandardError => e
  exit 143 if $stopping
  say("waiting for the database#{": #{e.message.strip}" if tries.positive?}") if (tries % 10).zero?
  tries += 1
  sleep 3
  retry
end

db = "#{ENV.fetch('PGHOST')}/#{ENV.fetch('PGDATABASE')}"
known = state
fits = known["fits"]
ours = File.exist?(INSTALLING) && File.read(INSTALLING) == db   # an install of this chart, in this database
interrupted = File.exist?(RUNNING)                              # an earlier Job stopped while it worked
if count.zero? && fits.any?
  fail!("the data volume belongs to an installed site, but the database is empty. Restore the database, or use a new data volume for a new site")
end
fail!("the database has tables but no complete OpenProject site; use an empty database") if count.positive? && !ours && !installed?
if fits.any? && older?(known["version"])
  fail!("the database belongs to OpenProject #{known['version']}; #{VERSION} cannot work with it. Going back needs the backup from before the update")
end

if ours || count.zero?
  fail!("admin-password needs 10 characters or more") if ENV.fetch("OPENPROJECT_SEED__ADMIN__USER__PASSWORD").size < 10
  File.write(RUNNING, "")
  write(INSTALLING, db)
  say("installing OpenProject #{VERSION}")
  fail!("install failed; the next try goes on from here") unless run("./docker/prod/seeder") && installed?
  fits = [CODE]
elsif !fits.include?(CODE)
  if interrupted || pending?
    File.write(RUNNING, "")
    say("updating the database for OpenProject #{VERSION}; the site answers 503 until it is done")
    sleep 5   # requests that are being served may finish
    unless run("./docker/prod/seeder") && !pending?
      fail!("update failed; the site stays closed. See the lines above, restore the backup if needed, and run the update again")
    end
    fits = [CODE]
  else
    say("OpenProject #{VERSION} needs no change of the database")
    fail!("loading the default data failed") unless run("./docker/prod/seeder", "--skip-migrate")
    fits += [CODE]
  end
end
write(STATE, JSON.dump("version" => VERSION, "fits" => fits))
[INSTALLING, RUNNING].each { |f| File.unlink(f) if File.exist?(f) }
say("done")
