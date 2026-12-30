<?php
// The demo: a small roastery with a start page, pages, news and pictures. Runs once, inside setup.php.
function picture(string $name, string $title, array $from, array $to, int $shape): string {
    $w = 1600; $h = 900; $i = imagecreatetruecolor($w, $h); $f = "/tmp/$name.jpg"; imageantialias($i, true);
    for ($y = 0; $y < $h; $y++) { $p = $y / $h; $c = imagecolorallocate($i, ...array_map(fn($a, $b) => (int) ($a + ($b - $a) * $p), $from, $to)); imageline($i, 0, $y, $w, $y, $c); }
    mt_srand($shape); for ($n = 0; $n < 14; $n++) { $c = imagecolorallocatealpha($i, 255, 255, 255, mt_rand(100, 120)); $d = mt_rand(120, 620); imagefilledellipse($i, mt_rand(0, $w), mt_rand(0, $h), $d, $d, $c); }
    imagejpeg($i, $f, 85); return must(['media', 'import', $f, "--title=$title", "--alt=$title", '--porcelain']);
}
$p = fn(string $t) => "<!-- wp:paragraph --><p>$t</p><!-- /wp:paragraph -->\n"; $h = fn(string $t) => "<!-- wp:heading --><h2 class=\"wp-block-heading\">$t</h2><!-- /wp:heading -->\n";
$list = fn(string ...$t) => '<!-- wp:list --><ul class="wp-block-list">' . implode('', array_map(fn($x) => "<!-- wp:list-item --><li>$x</li><!-- /wp:list-item -->", $t)) . "</ul><!-- /wp:list -->\n";
$make = fn(string $type, string $title, string $body, array $more = []) => must(['post', 'create', '-', "--post_type=$type", "--post_title=$title", '--post_status=publish', '--porcelain', ...$more], $body);
$news = must(['term', 'create', 'category', 'News', '--porcelain']); $how = must(['term', 'create', 'category', 'How to', '--porcelain']);
$pages = [
    'Welcome' => $p('We roast coffee in small batches, three streets from the harbour. Come by, or let us send you a bag.') . $h('This week') . $list('Fresh from the roaster: Harbour Blend', 'Saturday, 10:00: open tasting, no sign-up', 'New: filter paper made from old filter paper') . $p('This site is an example. Change it, or delete it and start with your own.'),
    'Our coffee' => $h('Harbour Blend') . $p('Round and dark, for milk drinks.') . $h('Morning Light') . $p('Bright, with a little lemon. Best as filter coffee.'),
    'Contact' => $p('Example Roastery, 1 Harbour Street. Open from Tuesday to Saturday, 9:00 to 17:00.'),
];
$ids = []; foreach ($pages as $t => $b) { $ids[$t] = $make('page', $t, $b); }
$posts = [
    ['Open tasting on Saturday', $news, $p('Six cups, six countries. We explain what to look for, you say what you like.'), [[111, 78, 55], [214, 168, 120]], 3],
    ['How to store coffee at home', $how, $p('Cool, dark and closed. Not in the fridge: coffee takes on the smell of everything around it.') . $list('Buy for two weeks, not for two months', 'Grind just before brewing'), [[38, 70, 83], [42, 157, 143]], 7],
    ['The new roaster has arrived', $news, $p('It took nine people and a very patient neighbour. The first batch is resting now.'), [[94, 45, 52], [231, 111, 81]], 11],
];
foreach ($posts as $n => [$t, $c, $b, [$x, $y], $s]) {
    $id = $make('post', $t, $b, ["--post_category=$c", '--post_date=' . date('Y-m-d H:i:s', time() - 86400 * (3 * $n + 1))]); must(['post', 'meta', 'set', $id, '_thumbnail_id', picture("demo-$n", $t, $x, $y, $s)]);
}
$blog = $make('page', 'News', ''); foreach (['show_on_front' => 'page', 'page_on_front' => $ids['Welcome'], 'page_for_posts' => $blog, 'blogdescription' => 'Coffee from the harbour'] as $k => $v) { must(['option', 'update', $k, $v]); }
say('demo: ' . count($pages) + 1 . ' pages and ' . count($posts) . ' posts with pictures');
