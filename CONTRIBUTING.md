# Contributing

1. Open an issue first for a new chart or a large change.
2. New chart: `hack/new-chart.sh <name> "<Display Name>" "<description>"`, then follow
   [CONVENTIONS.md](CONVENTIONS.md). New option names are added there first.
3. Every change to a chart bumps `version` in its `Chart.yaml` (SemVer) and updates
   `artifacthub.io/changes`.
4. Before opening a pull request:
   ```sh
   helm dependency update charts/<name>
   helm lint --strict charts/<name>
   for f in charts/<name>/ci/*-values.yaml; do helm lint --strict -f "$f" charts/<name>; done
   ```
5. Images come only from [hygorhernane/ocp-images](https://github.com/hygorhernane/ocp-images) or official
   redistributable sources, pinned by digest in releases. No images that need a login.
6. Commits are signed off (`git commit -s`), certifying the
   [Developer Certificate of Origin](https://developercertificate.org/).
