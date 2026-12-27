#!/bin/bash
# Read the site's own CSS and images from disk instead of from the web server.
# PHP's built-in server gives each worker its own connection queue. The worker that waits for
# wkhtmltopdf cannot answer, so a request that lands in its queue would never finish.
for arg in "$@"; do
  if [[ "$arg" == *.htm || "$arg" == *.html ]] && [ -f "$arg" ]; then
    sed -i -E 's#https?://(127\.0\.0\.1|localhost)(:[0-9]+)?/([^"'"'"' )?]+\.(css|png|jpe?g|gif|svg))#file:///var/www/html/\3#g' "$arg"
  fi
done
exec /usr/local/bin/wkhtmltopdf "$@"
