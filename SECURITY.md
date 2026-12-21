# Security policy

Report vulnerabilities privately through GitHub: **Security > Report a vulnerability** on this repository.
Do not open a public issue.

- Acknowledgement within 3 working days.
- Fix or mitigation for critical and high issues within 14 days, released as a new chart version with
  `artifacthub.io/containsSecurityUpdates: "true"`.
- Vulnerabilities in an application or image are fixed by a new image in
  [hygorhernane/ocp-images](https://github.com/hygorhernane/ocp-images) and a chart that pins it.

Supported: the latest minor version of each chart.
