require "active_support/core_ext/integer/time"

Rails.application.configure do
  # Settings specified here will take precedence over those in config/application.rb.

  # Code is not reloaded between requests.
  config.enable_reloading = false

  # Eager load code on boot. This eager loads most of Rails and
  # your application in memory, allowing both threaded web servers
  # and those relying on copy on write to perform better.
  # Rake tasks automatically ignore this option for performance.
  config.eager_load = true

  # Full error reports are disabled and caching is turned on.
  config.consider_all_requests_local = false
  config.action_controller.perform_caching = true

  # Ensures that a master key has been made available in ENV["RAILS_MASTER_KEY"], config/master.key, or an environment
  # key such as config/credentials/production.key. This key is used to decrypt credentials (and other encrypted files).
  # config.require_master_key = true

  # Disable serving static files from `public/`, relying on NGINX/Apache to do so instead.
  # config.public_file_server.enabled = false

  # Compress CSS using a preprocessor.
  # config.assets.css_compressor = :sass

  # Do not fall back to assets pipeline if a precompiled asset is missed.
  config.assets.compile = false

  # Enable serving of images, stylesheets, and JavaScripts from an asset server.
  # config.asset_host = "http://assets.example.com"

  # Specifies the header that your server uses for sending files.
  # config.action_dispatch.x_sendfile_header = "X-Sendfile" # for Apache
  # config.action_dispatch.x_sendfile_header = "X-Accel-Redirect" # for NGINX

  # Store uploaded files on Cloudinary in production. The :cloudinary service
  # is configured in config/storage.yml and reads the CLOUDINARY_URL env var.
  # Local disk would not survive Render deploys (ephemeral filesystem).
  config.active_storage.service = :cloudinary

  # Action Cable: allow connections from the Render hostname (and an optional
  # custom domain via APP_HOST). Without this, force_ssl + same-origin checks
  # will reject WebSocket upgrades and live updates will silently fail.
  config.action_cable.allowed_request_origins = [
    /https:\/\/.*\.onrender\.com/,
    ENV["APP_HOST"].present? ? "https://#{ENV["APP_HOST"]}" : nil
  ].compact

  # Render terminates SSL at its load balancer and forwards plain HTTP to the
  # app. assume_ssl tells Rails to treat those requests as HTTPS so cookies
  # are flagged secure and force_ssl below works correctly.
  config.assume_ssl = true

  # Force all access to the app over SSL, use Strict-Transport-Security, and use secure cookies.
  config.force_ssl = true

  # Log to STDOUT by default
  config.logger = ActiveSupport::Logger.new(STDOUT)
    .tap  { |logger| logger.formatter = ::Logger::Formatter.new }
    .then { |logger| ActiveSupport::TaggedLogging.new(logger) }

  # Prepend all log lines with the following tags.
  config.log_tags = [ :request_id ]

  # "info" includes generic and useful information about system operation, but avoids logging too much
  # information to avoid inadvertent exposure of personally identifiable information (PII). If you
  # want to log everything, set the level to "debug".
  config.log_level = ENV.fetch("RAILS_LOG_LEVEL", "info")

  # Use a different cache store in production.
  # config.cache_store = :mem_cache_store

  # Use a real queuing backend for Active Job — Solid Queue on the same
  # (single) production database, no separate `:queue` database (see the
  # "Single database configuration" section of the solid_queue README).
  # Requires a Solid Queue worker process running in production (bin/jobs);
  # dev/test stay on the default :async adapter.
  config.active_job.queue_adapter = :solid_queue
  # config.active_job.queue_name_prefix = "team_sync_production"

  config.action_mailer.perform_caching = false

  # Mail has no request context, so URL helpers in a mailer view need a host or
  # they raise "Missing host to link to!". APP_HOST is the declared knob (see
  # render.yaml); RENDER_EXTERNAL_HOSTNAME is Render's own auto-injected value
  # and is the fallback so mail links resolve even before a custom domain exists.
  # https because force_ssl is on above — an http:// reset link would just eat a
  # redirect, and some mail clients strip it.
  config.action_mailer.default_url_options = {
    host:     ENV["APP_HOST"].presence || ENV["RENDER_EXTERNAL_HOSTNAME"],
    protocol: "https"
  }

  # SMTP, entirely ENV-driven, so wiring up a provider is a dashboard change and
  # not a code change. NO provider is chosen here — that decision comes with
  # credentials attached and is deliberately not part of this arc.
  #
  # UNTIL SMTP_ADDRESS AND FRIENDS ARE SET, PRODUCTION MAIL DOES NOT SEND.
  # That is left loud on purpose: raise_delivery_errors defaults to true and is
  # NOT switched off below. A password reset with no SMTP configured raises and
  # is logged, rather than rendering "check your inbox" for a mail that was never
  # sent. Silence here would be strictly worse than a 500 — it would leave the
  # user waiting forever with nothing in the logs to explain it.
  config.action_mailer.delivery_method = :smtp
  config.action_mailer.smtp_settings = {
    address:              ENV["SMTP_ADDRESS"],
    port:                 ENV.fetch("SMTP_PORT", "587").to_i,
    user_name:            ENV["SMTP_USERNAME"],
    password:             ENV["SMTP_PASSWORD"],
    domain:               ENV["SMTP_DOMAIN"].presence || ENV["APP_HOST"].presence || ENV["RENDER_EXTERNAL_HOSTNAME"],
    authentication:       :plain,
    enable_starttls_auto: true
  }

  # Enable locale fallbacks for I18n (makes lookups for any locale fall back to
  # the I18n.default_locale when a translation cannot be found).
  config.i18n.fallbacks = true

  # Don't log any deprecations.
  config.active_support.report_deprecations = false

  # Do not dump schema after migrations.
  config.active_record.dump_schema_after_migration = false

  # Allow requests from the Render-assigned hostname and an optional custom
  # domain. Without this, every request is rejected with a "Blocked host" error.
  config.hosts << ENV["RENDER_EXTERNAL_HOSTNAME"] if ENV["RENDER_EXTERNAL_HOSTNAME"].present?
  config.hosts << ENV["APP_HOST"]                 if ENV["APP_HOST"].present?

  # Skip host authorization for the health check so Render's load balancer
  # (which hits /up without setting Host) doesn't trip the guard.
  config.host_authorization = { exclude: ->(request) { request.path == "/up" } }
end
