// Starts the example once, when Jenkins has loaded its queue: what is asked for earlier would be thrown away.
jenkins.util.Timer.get().schedule({
  def job = jenkins.model.Jenkins.get().getItemByFullName('demo/first-pipeline')
  if (job != null && job.lastBuild == null) { job.scheduleBuild2(0) }
} as Runnable, 20, java.util.concurrent.TimeUnit.SECONDS)
