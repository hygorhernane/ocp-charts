folder('demo') {
  displayName('Demo')
  description('An example made by the chart (demo.enabled). It is written again at every start of Jenkins.')
}
pipelineJob('demo/first-pipeline') {
  displayName('First pipeline')
  description('Every run gets a pod of its own on the cluster, and the pod goes away afterwards.')
  definition {
    cps {
      sandbox(true)
      script('''
pipeline {
  agent any
  options { timestamps(); timeout(time: 15, unit: 'MINUTES') }
  stages {
    stage('Where does it run?') {
      steps { sh 'echo "Pod $HOSTNAME, user ID $(id -u): not root, no rights in the cluster"; git --version' }
    }
    stage('Build') {
      steps { sh 'mkdir -p out && for part in catalogue cart payment; do echo "$part built" | tee -a out/shop.txt; done' }
    }
    stage('Tests') {
      parallel {
        stage('Unit tests') {
          steps { sh """printf '<testsuite name="shop" tests="3"><testcase classname="shop" name="catalogue" time="0.1"/><testcase classname="shop" name="cart" time="0.2"/><testcase classname="shop" name="payment" time="0.1"/></testsuite>' > out/tests.xml""" }
        }
        stage('Style') { steps { sh 'grep -c built out/shop.txt' } }
      }
    }
    stage('Keep the result') { steps { archiveArtifacts artifacts: 'out/shop.txt', fingerprint: true } }
  }
  post { always { junit 'out/tests.xml' } }
}
'''.stripIndent())
    }
  }
}
