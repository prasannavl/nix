<?php
if ($argc !== 3) {
    fwrite(STDERR, "usage: php " . basename($argv[0]) . " Z_PUSH_SOURCE AWL_INCLUDE\n");
    exit(64);
}
set_include_path(__DIR__ . ':' . $argv[1] . ':' . $argv[1] . '/include:' . $argv[2]);
date_default_timezone_set('UTC');
error_reporting(E_ALL & ~E_DEPRECATED);
set_error_handler(function ($level, $message, $file, $line) {
    if (error_reporting() & $level) {
        throw new ErrorException($message, 0, $level, $file, $line);
    }
    return false;
});
foreach (['DEBUG', 'WARN', 'ERROR', 'INFO', 'WBXML', 'FATAL'] as $i => $name) {
    define('LOGLEVEL_' . $name, $i);
}
class ZLog { public static function Write($level, $message) {} }
class BackendDiff {}

function same($actual, $expected, $case) {
    if ($actual !== $expected) {
        throw new RuntimeException($case . ': expected ' . var_export($expected, true) . ', got ' . var_export($actual, true));
    }
}

function setBackend($backend, $client) {
    (new ReflectionProperty(BackendCalDAV::class, '_caldav'))->setValue($backend, $client);
    (new ReflectionProperty(BackendCalDAV::class, '_caldav_path'))->setValue($backend, '/dav/');
}
