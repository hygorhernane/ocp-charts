<?php
// Plugins of the chart: download (mode startup), install or update, switch on. Downloads are fetched and checked while
// the site still works; a bad address or checksum stops the Job and changes nothing.
const PLUGIN_LIST = DATA . '/.chart-plugins.json';

// GLPI stops all plugins when its code changes, and after a new major version they stay stopped until somebody has
// checked them. 'on', 'suspended_by_update' or 'suspended_manually' (an administrator did it).
function plugins_mode(): string {
    return db()->query("SELECT value FROM glpi_configs WHERE context = 'core' AND name = 'plugins_execution_mode'")->fetch_row()[0] ?? 'on';
}

function plugins_to_do(array $site, int $state): array {
    if (!$site['plugins'] || !in_array($state, [CURRENT, OUTDATED], true)) { return $site['plugins']; }
    $mode = plugins_mode();
    if ($mode === 'suspended_manually') { say('an administrator suspended the plugins in GLPI: they are left as they are'); return []; }
    $upgrade = $state === OUTDATED || $mode === 'suspended_by_update';   // the second: an earlier try stopped after the upgrade
    $done = is_file(PLUGIN_LIST) ? json_decode(file_get_contents(PLUGIN_LIST), true) : [];
    return array_filter($site['plugins'], fn($p) => $upgrade || ($done[$p['name']] ?? null) !== plugin_id($p, $site));
}

function plugin_id(array $p, array $site): string {
    if ($site['pluginMode'] === 'startup') { return $p['sha256']; }
    $f = GLPI . "/plugins/{$p['name']}/setup.php";   // the image's plugin: its own version file tells a change
    return 'image:' . (is_file($f) ? sha1_file($f) : 'missing');
}

function plugins_fetch(array $plugins, array $site): bool {
    $done = is_file(PLUGIN_LIST) ? json_decode(file_get_contents(PLUGIN_LIST), true) : [];
    foreach ($site['pluginMode'] === 'startup' ? $plugins : [] as $p) {
        if (($done[$p['name']] ?? null) !== $p['sha256'] && !plugin_fetch($p)) { return false; }
    }
    return true;
}

function plugin_dir(string $name): string { return (getenv('GLPI_MARKETPLACE_DIR') ?: DATA . '/marketplace') . "/$name"; }

// After a new major version: only the chart's plugins start again. Others, installed by hand, are switched off first,
// because one that does not fit the new GLPI could break the site.
function plugins_resume(array $site): bool {
    if (plugins_mode() !== 'suspended_by_update') { return true; }
    $db = db();
    $mine = implode(',', array_map(fn($p) => "'" . $db->real_escape_string($p['name']) . "'", $site['plugins']));
    $others = array_column($db->query("SELECT directory FROM glpi_plugins WHERE state = 1 AND directory NOT IN ($mine)")->fetch_all(), 0);
    if ($others) {
        $db->query("UPDATE glpi_plugins SET state = 4 WHERE state = 1 AND directory NOT IN ($mine)");   // 1 active, 4 installed but off
        say('switched off, because they are not in plugins.list: ' . implode(', ', $others) . '. Update them in GLPI, then switch them on');
    }
    return console('plugin:resume_execution') === 0;
}

function plugins_apply(array $plugins, array $site): bool {
    if ($plugins && !plugins_resume($site)) { say('the plugins could not be resumed'); return false; }
    foreach ($plugins as $p) {
        $name = $p['name'];
        $done = is_file(PLUGIN_LIST) ? json_decode(file_get_contents(PLUGIN_LIST), true) : [];
        if (is_dir($new = plugin_dir(".new-$name"))) {
            if (is_dir(plugin_dir($name))) { rename(plugin_dir($name), plugin_dir(".old-$name")) || exit(1); }
            rename("$new/$name", plugin_dir($name)) || exit(1);
            remove_dir($new); remove_dir(plugin_dir(".old-$name"));
        }
        // --force: also runs the plugin's update steps when an older version is installed.
        if (console('plugin:install', '--force', "--username={$site['adminUser']}", $name) !== 0 || console('plugin:activate', $name) !== 0) {
            say("plugin $name failed"); return false;
        }
        $done[$name] = plugin_id($p, $site);
        file_put_contents(PLUGIN_LIST, json_encode($done)) || exit(1);
    }
    return true;
}

function plugin_fetch(array $p): bool {
    $name = $p['name'];
    say("downloading plugin $name");
    preg_match('/\.(tar\.gz|tgz|tar\.bz2|zip)$/', (string) parse_url($p['url'], PHP_URL_PATH), $m) || $m = [1 => 'tar.gz'];
    $file = "/tmp/$name." . $m[1];
    $out = fopen($file, 'w');
    $c = curl_init($p['url']);
    curl_setopt_array($c, [CURLOPT_FILE => $out, CURLOPT_FOLLOWLOCATION => true, CURLOPT_FAILONERROR => true, CURLOPT_PROTOCOLS_STR => 'https', CURLOPT_TIMEOUT => 600, CURLOPT_USERAGENT => 'glpi-chart']);
    $ok = curl_exec($c); fclose($out);
    if (!$ok) { say('download failed: ' . curl_error($c)); return false; }
    if (!hash_equals(strtolower($p['sha256']), hash_file('sha256', $file))) { say("plugin $name: the file's sha256 is " . hash_file('sha256', $file) . ', not the one in the list'); return false; }
    $new = plugin_dir(".new-$name");
    remove_dir($new); remove_dir(plugin_dir(".old-$name"));
    try { (new PharData($file))->extractTo($new); } catch (Throwable $e) { say("plugin $name: " . $e->getMessage()); remove_dir($new); return false; }
    unlink($file);
    if (!is_file("$new/$name/setup.php")) { say("plugin $name: the archive has no folder $name with a setup.php"); remove_dir($new); return false; }
    return true;
}

function remove_dir(string $d): void {
    if (!is_dir($d)) { return; }
    foreach (new RecursiveIteratorIterator(new RecursiveDirectoryIterator($d, FilesystemIterator::SKIP_DOTS), RecursiveIteratorIterator::CHILD_FIRST) as $f) {
        $f->isDir() && !$f->isLink() ? rmdir($f->getPathname()) : unlink($f->getPathname());
    }
    rmdir($d);
}
