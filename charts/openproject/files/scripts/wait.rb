# Init step of the web and worker pods: wait until the setup Job has made the database fit this image.
require "/scripts/chart"

%w[TERM INT].each { |s| trap(s) { exit!(143) } }
told = false
while Chart.closed?
  s = Chart.state
  if !File.exist?(Chart::RUNNING) && s["fits"].any? && Chart.older?(s["version"])
    Chart.say("the database belongs to OpenProject #{s['version']}, newer than this image")
    exit 1
  end
  Chart.say("waiting for the setup Job") unless told
  told = true
  sleep 2
end
Chart.say("the site is ready")
