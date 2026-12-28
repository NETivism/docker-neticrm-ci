#!/bin/bash
sleep 10
while ! pgrep -u mysql mysqld > /dev/null; do sleep 3; done

REPOSDIR=`pwd`
if [ ! -f $REPOSDIR/civicrm-version.txt ]; then
  REPOSDIR='/mnt/neticrm-10/civicrm'
fi

export DRUPAL=10
export DRUPAL_ROOT=/var/www/html
DB="neticrmci"
PW="123456"
export RUNPORT=8080

echo "export TERM=xterm" >> /root/.bashrc
echo "export DRUPAL_ROOT=/var/www/html" >> /root/.bashrc
echo "export CIVICRM_TEST_DSN=mysqli://root@localhost/neticrmci" >> /root/.bashrc
export CIVICRM_TEST_DSN=mysqli://root@localhost/neticrmci

date +"@ %Y-%m-%d %H:%M:%S %z"
echo "CI for Drupal-$DRUPAL + netiCRM"

EXISTSDB=`mysql -uroot -e "SHOW DATABASES" | grep neticrmci | wc -l`
if [ "$EXISTSDB" = "0" ]; then
  echo "Install new database $DB"
  mysql -uroot -e "CREATE DATABASE $DB CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci;"
fi

cd $DRUPAL_ROOT

if [ ! -f $DRUPAL_ROOT/sites/default/settings.php ]; then
  cd /var/www/html
  composer update "drupal/core-*" --with-all-dependencies

  # correct drush installation
  composer require "drush/drush:^13.8" --with-all-dependencies

  # keep the mail of the test site in files. PHP ignores auto_prepend_file for a router script, so the router loads it.
  sed -i "/^\$url = parse_url/i require_once '/usr/local/share/neticrm-ci/mail-log.php';" vendor/drush/drush/misc/d8-rs-router.php

  # add drush to PATH in bash.bashrc for future sessions
  if ! grep -q "/var/www/html/vendor/bin" /etc/bash.bashrc; then
    echo 'export PATH="/var/www/html/vendor/bin:$PATH"' >> /etc/bash.bashrc
  fi

  # add drush to PATH for current script execution
  export PATH="/var/www/html/vendor/bin:$PATH"
  cd /usr/local/bin && ln -s /var/www/html/vendor/bin/drush drush
  cd /var/www/html

  echo "Install Drupal ..."
  date +"@ %Y-%m-%d %H:%M:%S %z"
  sleep 5s
  # site default and admin user timezone: drupal 10 otherwise defaults to UTC and
  # civicrm dates (e.g. membership start date) differ from the tests between 00:00-08:00
  drush -vv --yes site-install standard --account-name=admin --db-url=mysql://root:@localhost/$DB --account-pass=$PW --site-name=netiCRM install_configure_form.date_default_timezone=Asia/Taipei

  if [ -f $DRUPAL_ROOT/sites/default/settings.php ]; then
    echo 'date_default_timezone_set("Asia/Taipei");' >> $DRUPAL_ROOT/sites/default/settings.php
    echo 'ini_set("error_reporting", E_ALL & ~E_NOTICE & ~E_STRICT & ~E_DEPRECATED & ~E_WARNING);' >> $DRUPAL_ROOT/sites/default/settings.php
    echo "\$base_url='';" >> $DRUPAL_ROOT/sites/default/settings.php
    echo "\$settings['civicrm_demo.sample_data_ci'] = TRUE;" >> $DRUPAL_ROOT/sites/default/settings.php
    echo "\$config['system.performance']['js']['preprocess'] = FALSE;" >> $DRUPAL_ROOT/sites/default/settings.php
  fi

  echo "Install netiCRM ..."
  ln -s $REPOSDIR $DRUPAL_ROOT/modules/civicrm
  cd $DRUPAL_ROOT

  drush --yes cc drush
  drush --yes cr
  drush --yes pm:install civicrm
  drush --yes pm:install civicrm_allpay
  drush --yes pm:install civicrm_spgateway
  drush --yes pm:install neticrm_drush
  drush --yes pm:install civicrm_demo
  # receipt templates and tasks for the receipt tests
  if [ -f $REPOSDIR/tests/ci/receipt-setup.php ]; then
    drush php:script receipt-setup.php --script-path=$REPOSDIR/tests/ci
  fi

  # add permission for unit testing
  drush role-add-perm anonymous 'profile create,register for events,access CiviMail subscribe/unsubscribe pages,access all custom data,view event info,view public CiviMail content,make online contributions'
  drush role-add-perm authenticated 'profile create,register for events,access CiviMail subscribe/unsubscribe pages,access all custom data,view event info,view public CiviMail content,make online contributions,profile edit'

  # add user login block to front page
  mkdir /tmp/config
  printf "langcode: en\nstatus: true\ndependencies:\n  module:\n    - user\n  theme:\n    - olivero\nid: userlogin\ntheme: olivero\nregion: sidebar\nweight: 0\nprovider: null\nplugin: user_login_block\nsettings:\n  id: user_login_block\n  label: 'User login'\n  label_display: visible\n  provider: user\nvisibility: {  }" > /tmp/config/block.block.userlogin.yml
  printf "langcode: en\nstatus: true\ndependencies:\n  module:\n    - image\n    - user\nid: user.user.default\ntargetEntityType: user\nbundle: user\nmode: default\ncontent:\n  member_for:\n    settings: {  }\n    third_party_settings: {  }\n    weight: 1\n    region: content\n  user_picture:\n    type: image\n    label: hidden\n    settings:\n      image_link: content\n      image_style: thumbnail\n      image_loading:\n        attribute: lazy\n    third_party_settings: {  }\n    weight: 0\n    region: content\n  civicrm_dashboard:\n    settings: {  }\n    third_party_settings: {  }\n    weight: 3\n    region: content\n  civicrm_profiles:\n    settings: {  }\n    third_party_settings: {  }\n    weight: 4\n    region: content\n  civicrm_record:\n    settings: {  }\n    third_party_settings: {  }\n    weight: 2\n    region: content\nhidden:\n\n" > /tmp/config/core.entity_view_display.user.user.default.yml
  drush --yes config:import --source=/tmp/config --partial

  chown -R www-data /var/www/html/sites/default/files
fi

# wait for drupal runserver (managed by supervisord)
# (re)start runserver: it may have gone FATAL while site-install was running
supervisorctl start drupal > /dev/null 2>&1
WAITED=0
until netstat -an 2>/dev/null | grep "${RUNPORT}.*LISTEN"; do
  sleep 2
  WAITED=$((WAITED + 2))
  if [ "$WAITED" -ge 120 ]; then
    echo "drush runserver not listening on ${RUNPORT} after 120s"
    supervisorctl status
    tail -n 50 /var/www/html/log/supervisor/drupal.log
    exit 1
  fi
done

# initialize playwright
echo "Link playwright for testing project"
if [ -d $DRUPAL_ROOT/modules/civicrm/tests/playwright ]; then
  cd $DRUPAL_ROOT/modules/civicrm/tests/playwright 
  npm link @playwright/test
  npm link dotenv
  pwd
  echo -e "# .env file\nlocalUrl=http://127.0.0.1:$RUNPORT/\nadminUser=admin\nadminPwd=123456" >> $DRUPAL_ROOT/modules/civicrm/tests/playwright/setup.env

  npx playwright install --with-deps chromium
  cd $DRUPAL_ROOT
fi

# testing...
echo "Running test..."

