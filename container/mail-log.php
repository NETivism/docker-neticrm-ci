<?php
// Keep outgoing mail in files so browser tests can read it. Nothing is sent.
// Only for the test web server: PHPUnit defines its own CIVICRM_MAIL_LOG path.
if (PHP_SAPI === 'cli-server' && !defined('CIVICRM_MAIL_LOG')) {
  // One file for each request, because tests run in parallel.
  if (!is_dir('/tmp/neticrm-mail')) {
    @mkdir('/tmp/neticrm-mail');
  }
  define('CIVICRM_MAIL_LOG', '/tmp/neticrm-mail/' . uniqid(getmypid() . '-', TRUE) . '.eml');
}
