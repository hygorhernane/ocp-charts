<?php
/* Plugin Name: Rules of the chart
 * Description: Closed doors and e-mail as set in the chart's values. It cannot be changed here. */
$chart = json_decode(file_get_contents('/config/site.json'), true); $doors = $chart['doors'];
if (!$doors['xmlrpc']) { add_filter('xmlrpc_enabled', '__return_false'); add_filter('wp_headers', function ($h) { unset($h['X-Pingback']); return $h; }); remove_action('wp_head', 'rsd_link'); }
remove_action('wp_head', 'wp_generator'); add_filter('the_generator', '__return_empty_string');
if (!$doors['userListing']) {
    add_filter('rest_endpoints', function ($e) { if (!is_user_logged_in()) { foreach (array_keys($e) as $r) { if (str_starts_with($r, '/wp/v2/users')) { unset($e[$r]); } } } return $e; });
    add_action('template_redirect', function () { if (isset($_GET['author']) && !is_user_logged_in()) { wp_safe_redirect(home_url('/')); exit; } }, 0);
    add_filter('wp_sitemaps_add_provider', fn($p, $name) => $name === 'users' ? false : $p, 10, 2);
    add_filter('oembed_response_data', function ($d) { unset($d['author_name'], $d['author_url']); return $d; });
}
// The same words for a wrong name and a wrong password.
add_filter('login_errors', fn() => __('<strong>Error:</strong> The name or the password is not correct.'));
if ($m = $chart['smtp']) {
    add_action('phpmailer_init', function ($mail) use ($m) {
        $mail->isSMTP(); $mail->Host = $m['host']; $mail->Port = $m['port']; $mail->SMTPSecure = ['starttls' => 'tls', 'ssl' => 'ssl', 'none' => ''][$m['security']]; $mail->SMTPAutoTLS = $m['security'] === 'starttls';
        if ($m['username'] !== '') { $mail->SMTPAuth = true; $mail->Username = $m['username']; $mail->Password = trim(file_get_contents('/secrets/smtp-password')); }
    });
    add_filter('wp_mail_from', fn() => $m['from']); add_filter('wp_mail_from_name', fn() => wp_specialchars_decode(get_option('blogname'), ENT_QUOTES));
}
