<?php
require __DIR__ . '/test-bootstrap.php';
require 'z_caldav.php';
require 'backend/caldav/caldav.php';

class ReportFixture extends CalDAVClient {
    public $xml;
    public $code = 207;
    public $request;
    public $responses = [];
    public $tokens = [];

    public function DoRequest($url, $method, $content = null, $content_type = 'text/plain') {
        same($method, 'REPORT', 'report method');
        $this->request = new SimpleXMLElement($content);
        $this->tokens[] = (string) $this->request->children('DAV:')->{'sync-token'};
        [$this->httpResponseCode, $xml] = array_shift($this->responses) ?? [$this->code, $this->xml];
        $this->ParseResponse($xml);
    }
}

function multistatus($rows, $token = '') {
    return '<?xml version="1.0"?><D:multistatus xmlns:D="DAV:" xmlns:C="urn:ietf:params:xml:ns:caldav">'
        . $rows . '<D:sync-token>' . $token . '</D:sync-token></D:multistatus>';
}

$event = '<D:response><D:href>/dav/personal/active.ics</D:href><D:propstat><D:prop><D:getetag>"r1"</D:getetag>'
    . '<C:calendar-data>calendar</C:calendar-data></D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response>';
$deleted = '<D:response><D:href>/dav/personal/gone.ics</D:href><D:status>HTTP/1.1 404 Not Found</D:status></D:response>';
$invalid = '<D:response><D:href>/dav/personal/</D:href></D:response>'
    . '<D:response><D:href>/dav/personal/failed.ics</D:href><D:propstat><D:prop><D:getetag>"bad"</D:getetag></D:prop>'
    . '<D:status>HTTP/1.1 404 Not Found</D:status></D:propstat></D:response>'
    . '<D:response><D:href>/dav/personal/error.ics</D:href><D:status>HTTP/1.1 500 Error</D:status></D:response>'
    . '<D:response><D:status>HTTP/1.1 404 Not Found</D:status></D:response>'
    . '<D:response><D:href>/dav/personal/empty.ics</D:href><D:propstat><D:prop><D:getetag/></D:prop>'
    . '<D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response><D:response/>';
$wire = new ReportFixture('http://127.0.0.1:1/dav/', '', '');
$wire->xml = multistatus($event . $deleted . $invalid, 't&amp;1');
$row = ['href' => 'active.ics', 'etag' => 'r1', 'data' => 'calendar'];
same($wire->DoCalendarQuery('', '/dav/personal/'), [$row], 'calendar query object rows');
same($wire->GetSync('/dav/personal/', false, true), ['entries' => [$row], 'reconcile' => true], 'first poll without baseline reconciles');
same($wire->GetSync('/dav/personal/', true, true), ['entries' => [$row], 'reconcile' => false], 'explicit initial snapshot omits deletions');
same($wire->GetSync('/dav/personal/', false, true), ['entries' => [$row, ['href' => 'gone.ics', 'deleted' => true]], 'reconcile' => false], 'mixed incremental results');
same((string) $wire->request->children('DAV:')->{'sync-token'}, 't&1', 'escaped opaque token');
same($wire->GetSync('/dav/personal/', false, false), ['entries' => [$row], 'reconcile' => false], 'non-native polling ignores tombstones');
$backend = new BackendCalDAV();
setBackend($backend, $wire);
$backend->ChangesSinkInitialize('Cpersonal');
$wire->xml = multistatus($deleted, 't2');
same($backend->ChangesSink(0), ['Cpersonal'], 'deletion-only poll notifies ActiveSync');
$wire->xml = multistatus($invalid, 't3');
same($backend->ChangesSink(0), [], 'partial and failed entries do not notify');
same((string) $wire->request->children('DAV:')->{'sync-token'}, 't2', 'deletion-only report advances token');
$wire->xml = 'no report';
same($backend->ChangesSink(0), [], 'failed report cannot replay stale rows');
$wire->xml = '<?xml version="1.0"?><D:multistatus xmlns:D="DAV:">' . $event;
same($backend->ChangesSink(0), [], 'malformed report cannot use partial rows');

$expired = '<D:error xmlns:D="DAV:"><D:valid-sync-token/></D:error>';
$wire->tokens = [];
$wire->responses = [[503, $expired], [403, '<?xml version="1.0"?><D:error xmlns:D="DAV:"/>']];
same($backend->ChangesSink(0), [], 'transient error does not reset the token');
same($backend->ChangesSink(0), [], 'unrelated forbidden response does not reset the token');
same($wire->tokens, ['t3', 't3'], 'other HTTP errors neither reset nor retry');
$wire->responses = [[207, multistatus($event)], [403, $expired], [207, multistatus('', 't4')], [207, multistatus('', 't5')]];
same($backend->ChangesSink(0), [], 'native response without a token does not advance or notify');
same($backend->ChangesSink(0), ['Cpersonal'], 'empty replacement baseline still triggers reconciliation');
same($backend->ChangesSink(0), [], 'fresh token does not notify again for an empty delta');
same(array_slice($wire->tokens, 2), ['t3', 't3', '', 't4'], 'recovery retries once and then uses the new token');

$wire->responses = [[403, $expired], [503, 'unavailable'], [207, multistatus('', 't6')]];
same($backend->ChangesSink(0), [], 'failed retry does not establish a baseline');
same($backend->ChangesSink(0), ['Cpersonal'], 'next poll retries baseline without an expired token');
same(array_slice($wire->tokens, -3), ['t5', '', ''], 'only one retry per poll');
setBackend($backend, new class {
    public function GetEventsList(...$args) { return [['href' => 'partial.ics'], ['href' => 'active.ics', 'etag' => 'r1']]; }
    public function GetEntryByUid(...$args) { return []; }
});
same($backend->GetMessageList('Cpersonal', 0), [['id' => 'active.ics', 'flags' => '1', 'mod' => 'r1']], 'listing excludes incomplete records');
same($backend->StatMessage('Cpersonal', 'missing.ics'), false, 'empty stat fails without warnings');
echo "CalDAV REPORT and ChangesSink: OK\n";
