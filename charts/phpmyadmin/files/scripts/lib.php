<?php
// Shared by the chart's scripts and phpMyAdmin's settings.
function chart_settings(): array { return json_decode((string) file_get_contents('/settings/settings.json'), true, 32, JSON_THROW_ON_ERROR); }
/** The authorities that certificates are checked against. */
function chart_ca(): string { return is_readable('/ca/ca.pem') ? '/ca/ca.pem' : '/etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem'; }
/** Every server has tables of its own for what people save. They follow the server's name in the list, not its address. */
function chart_prefix(string $server): string { return 'p' . substr(hash('sha256', $server), 0, 8) . '__'; }
