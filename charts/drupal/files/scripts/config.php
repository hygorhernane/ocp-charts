<?php
// Run by Drush inside Drupal: the configuration from the chart (drupal.config), written only where it differs.
use Drupal\Component\Utility\NestedArray;

$site = json_decode(file_get_contents('/config/site.json'), true);
$want = $site['config'];
if ($site['cron'] && \Drupal::moduleHandler()->moduleExists('automated_cron')) {   // the cron pod does it, not a visitor's request
    $want['automated_cron.settings'] = ($want['automated_cron.settings'] ?? []) + ['interval' => 0];
}
foreach ($want as $name => $values) {
    $c = \Drupal::configFactory()->getEditable($name);
    if ($c->isNew()) { throw new \RuntimeException("drupal.config: the site has no configuration named $name"); }
    $new = NestedArray::mergeDeepArray([$c->getRawData(), $values], true);
    if ($new !== $c->getRawData()) { $c->setData($new)->save(); fwrite(STDERR, "configuration $name changed\n"); }
}
