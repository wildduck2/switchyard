<?php
// The nginx course's PHP page, /srv/php/index.php: JSON with what PHP-FPM got from nginx, so a
// lesson can see what fastcgi_params and SCRIPT_FILENAME turned the request into.
header('Content-Type: application/json');
header('X-App: php');
$out = ['app' => 'php', 'php' => PHP_VERSION];
foreach (['SCRIPT_FILENAME', 'SCRIPT_NAME', 'PATH_INFO', 'REQUEST_URI', 'QUERY_STRING', 'REQUEST_METHOD',
          'DOCUMENT_ROOT', 'SERVER_PROTOCOL', 'HTTPS', 'REMOTE_ADDR'] as $k) {
    $out[strtolower($k)] = $_SERVER[$k] ?? null;
}
$out['headers'] = function_exists('getallheaders') ? getallheaders() : [];
echo json_encode($out, JSON_UNESCAPED_SLASHES), "\n";
