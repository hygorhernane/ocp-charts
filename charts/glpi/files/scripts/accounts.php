<?php
// After an install: the admin's name and password from the chart, the other default accounts disabled.
require __DIR__ . '/boot.php';
$site = json_decode(file_get_contents('/config/site.json'), true);
$password = rtrim(file_get_contents('/secrets/admin-password'), "\r\n");
if ($password === '') { fwrite(STDERR, "the admin password is empty\n"); exit(1); }
// Straight to the table: User::update() would need a signed-in user and the password policy of a person.
$DB->update('glpi_users', ['name' => $site['adminUser'], 'password' => Auth::getPasswordHash($password), 'password_last_update' => date('Y-m-d H:i:s')], ['id' => 2]);
foreach (['tech', 'normal', 'post-only'] as $name) {
    $DB->update('glpi_users', ['is_active' => 0, 'password' => Auth::getPasswordHash(bin2hex(random_bytes(24)))], ['name' => $name, 'authtype' => 1]);
}
$left = User::checkDefaultPasswords();
if ($left) { fwrite(STDERR, 'accounts with a default password: ' . implode(', ', $left) . "\n"); exit(1); }
echo "accounts secured\n";
