<?php
require __DIR__ . '/test-bootstrap.php';
require 'lib/utils/timezoneutil.php';
require 'iCalendar.php';
require 'backend/caldav/caldav.php';

define('SYNC_STATUS_SERVERERROR', 5);
class StatusException extends RuntimeException {}

function timezoneBlob($bias, $standard = '', $daylight = '', $stdBias = 0, $dstBias = 0, $end = [], $start = []) {
    $fields = fn ($transition) => pack('v8', ...array_pad($transition, 8, 0));
    return base64_encode(pack('Va64', $bias, $standard) . $fields($end)
        . pack('Va64', $stdBias, $daylight) . $fields($start) . pack('V', $dstBias));
}

$wchar = fn ($name) => mb_convert_encoding($name, 'UTF-16LE', 'UTF-8');
$eventStart = strtotime('2026-08-03T01:30:00Z');
$zone = fn ($blob) => BackendCalDAV::tzidFromMSTZ($blob, $eventStart);
foreach ([
    'UTF-16LE standard' => [timezoneBlob(-480, $wchar('Singapore Standard Time')), 'Asia/Singapore'],
    'legacy ASCII' => [timezoneBlob(-480, 'Singapore Standard Time'), 'Asia/Singapore'],
    'daylight name fallback' => [timezoneBlob(-480, 'unknown', $wchar('Singapore Standard Time')), 'Asia/Singapore'],
    'known dotted alias' => [timezoneBlob(-60, $wchar('W. Europe Standard Time'), '', 0, -60, [0, 10, 0, 5, 3], [0, 3, 0, 5, 2]), TimezoneUtil::GetPhpTimezoneFromWinTZName('W Europe Standard Time')],
    'mislabeled fixed offset' => [timezoneBlob(300, $wchar('Singapore Standard Time')), 'Etc/GMT+5'],
    'seasonal name on fixed offset' => [timezoneBlob(300, $wchar('Eastern Standard Time')), 'Etc/GMT+5'],
    'mismatched standard name, valid daylight name' => [timezoneBlob(-480, $wchar('Eastern Standard Time'), $wchar('Singapore Standard Time')), 'Asia/Singapore'],
    'invalid rule with recognized name' => [timezoneBlob(300, $wchar('Eastern Standard Time'), '', 0, -60, [0, 11, 0, 8, 2], [0, 3, 0, 2, 2]), null],
    'unknown name, fixed UTC+8' => [timezoneBlob(-480, 'unknown'), 'Etc/GMT-8'],
    'fixed UTC-5' => [timezoneBlob(300), 'Etc/GMT+5'],
    'fixed UTC' => [timezoneBlob(0), 'Etc/GMT'],
    'positive fractional with standard bias' => [timezoneBlob(-300, '', '', -30), '+0530'],
    'negative fractional' => [timezoneBlob(210), '-0330'],
    'invalid rule' => [timezoneBlob(300, '', '', 0, -60, [0, 11, 0, 8, 2], [0, 3, 0, 2, 2]), null],
    'invalid offset' => [timezoneBlob(-1440), null],
    'invalid encoding' => ['%%%', null],
    'truncated blob' => [base64_encode('short'), null],
] as $label => [$blob, $expected]) {
    same($zone($blob), $expected, $label);
}

foreach ([
    [timezoneBlob(300, '', '', 0, -60, [0, 11, 0, 1, 2], [0, 3, 0, 2, 2]), strtotime('2026-03-08T07:00:00Z'), -18000, -14400],
    [timezoneBlob(300, '', '', 0, -60, [2026, 11, 0, 1, 2], [2026, 3, 0, 8, 2]), strtotime('2026-03-08T07:00:00Z'), -18000, -14400],
    [timezoneBlob(-600, '', '', 0, -60, [0, 4, 0, 1, 3], [0, 10, 0, 1, 2]), strtotime('2026-10-03T16:00:00Z'), 36000, 39600],
] as [$blob, $transition, $before, $after]) {
    $id = $zone($blob);
    same(is_string($id), true, 'unnamed DST resolves to a zone');
    $tz = new DateTimeZone($id);
    same($tz->getOffset(new DateTimeImmutable('@' . ($transition - 1))), $before, 'offset before transition');
    same($tz->getOffset(new DateTimeImmutable('@' . $transition)), $after, 'offset after transition');
}

$eastern = timezoneBlob(300, $wchar('Eastern Standard Time'), '', 0, -60, [0, 11, 0, 1, 2], [0, 3, 0, 2, 2]);
if (class_exists('IntlTimeZone')) {
    same(BackendCalDAV::tzidFromMSTZ($eastern, $eventStart, true), 'America/New_York', 'consistent name preserves regional intent');
}
$oldUsRules = timezoneBlob(300, $wchar('Singapore Standard Time'), '', 0, -60, [0, 10, 0, 5, 2], [0, 4, 0, 1, 2]);
$oldStart = strtotime('2006-08-01T12:00:00Z');
same(is_string(BackendCalDAV::tzidFromMSTZ($oldUsRules, $oldStart)), true, 'historical rules can match a single event');
same(BackendCalDAV::tzidFromMSTZ($oldUsRules, $oldStart, true), null, 'an accidental match in one year cannot drive a timed series');
$absolute = timezoneBlob(300, '', '', 0, -60, [2026, 11, 0, 1, 2], [2026, 3, 0, 8, 2]);
same(BackendCalDAV::tzidFromMSTZ($absolute, $eventStart, true), null, 'unnamed absolute dates do not define a repeating timezone');
$mislabeledEastern = timezoneBlob(300, $wchar('Singapore Standard Time'), '', 0, -60, [0, 11, 0, 1, 2], [0, 3, 0, 2, 2]);
$resolvedEastern = new DateTimeZone(BackendCalDAV::tzidFromMSTZ($mislabeledEastern, $eventStart, true));
same($resolvedEastern->getOffset(new DateTimeImmutable('2027-07-01Z')), -14400, 'repeating wire rules override an unrelated recognized name');

$backend = new BackendCalDAV();
$call = fn ($method, ...$args) => (new ReflectionMethod($backend, $method))->invoke($backend, ...$args);
$appointment = (object) ['starttime' => $eventStart, 'endtime' => $eventStart + 3600,
    'alldayevent' => 0, 'subject' => 'Fixed offset fixture', 'timezone' => timezoneBlob(-345),
    'recurrence' => (object) ['type' => 0, 'occurrences' => 2]];
$ics = $call('_ParseASToVCalendar', $appointment, 'Cpersonal', 'fixture');
$calendar = new iCalComponent($ics);
$event = $calendar->GetComponents('VEVENT')[0];
$tzid = $event->GetPParamValue('DTSTART', 'TZID');
same($tzid, 'Asia/Kathmandu', 'serialize a DAV-compatible stable TZID');
same($event->GetPValue('DTSTART'), '20260803T071500', 'wall clock in fractional offset');
same($event->GetPValue('RRULE'), 'FREQ=DAILY;COUNT=2', 'recurring event keeps its rule');
same(str_contains($ics, 'TZOFFSETTO:+0545'), true, 'explicit fixed VTIMEZONE');
$fixedEastern = clone $appointment;
$fixedEastern->timezone = timezoneBlob(300, $wchar('Eastern Standard Time'));
$fixedEvent = (new iCalComponent($call('_ParseASToVCalendar', $fixedEastern, 'Cpersonal', 'fixed')))->GetComponents('VEVENT')[0];
same($fixedEvent->GetPParamValue('DTSTART', 'TZID'), 'Etc/GMT+5', 'recurrence keeps fixed offset despite a seasonal name');
same($fixedEvent->GetPValue('DTSTART'), '20260802T203000', 'recurrence keeps wire wall time across the UTC date boundary');
$tzid = TimezoneUtil::GetPhpSupportedTimezone($tzid);
same(TimezoneUtil::MakeUTCDate($event->GetPValue('DTSTART'), $tzid), $eventStart, 'fractional CalDAV readback');
same($zone($call('_GetTimezoneString', $tzid, $eventStart)), '+0545', 'fractional ActiveSync blob round trip');
foreach (['America/New_York', 'Australia/Sydney'] as $named) {
    $roundTrip = new DateTimeZone($zone($call('_GetTimezoneString', $named, $eventStart)));
    $original = new DateTimeZone($named);
    foreach (['2026-01-15', '2026-07-15'] as $date) {
        $day = new DateTimeImmutable($date);
        same($roundTrip->getOffset($day), $original->getOffset($day), $named . ' fall-back round trip on ' . $date);
    }
}
same($call('_GetDateFromUTC', 'Ymd', strtotime('2026-08-02T20:00:00Z'), $appointment->timezone), '20260803', 'all-day local date');

$unsupported = clone $appointment;
$unsupported->timezone = timezoneBlob(-301);
try {
    $call('_ParseASToVCalendar', $unsupported, 'Cpersonal', 'unsupported');
    throw new RuntimeException('unrepresentable timed recurrence was silently written');
} catch (StatusException $e) {
    same($e->getCode(), SYNC_STATUS_SERVERERROR, 'unrepresentable timed recurrence fails closed');
}
unset($unsupported->recurrence);
$oneTime = new iCalComponent($call('_ParseASToVCalendar', $unsupported, 'Cpersonal', 'unsupported'));
same($oneTime->GetComponents('VEVENT')[0]->GetPValue('DTSTART'), '20260803T013000Z', 'unrepresentable one-time offset keeps the UTC instant');
echo "ActiveSync timezone names, offsets, DST and serialized round trip: OK\n";
