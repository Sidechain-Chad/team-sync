require "test_helper"

# The app is hosted on Render's free plan, which has no background workers and
# no way to notice that something quietly needs one: jobs would queue up and
# never run, with no error anywhere. These pin the setup that makes it work.
#
# They read config files rather than runtime state for the reason given in
# MailerConfigurationTest: a test process can't observe production's config.
class FreeHostingTest < ActiveSupport::TestCase
  # Render refuses outbound traffic on these from a free web service.
  # https://render.com/docs/free
  BLOCKED_SMTP_PORTS = %w[25 465 587].freeze

  test "every service in the blueprint is on the free plan" do
    assert_equal ["free"], blueprint["services"].map { |service| service["plan"] }.uniq
    assert_equal ["web"], blueprint["services"].map { |service| service["type"] },
      "workers and cron jobs have no free plan on Render"
  end

  test "the web service runs the job queue itself" do
    assert_equal "true", web_env["SOLID_QUEUE_IN_PUMA"]
    assert_match(/plugin :solid_queue/, puma_config)
    # :async keeps the queue in Puma's own process. The default, :fork, starts
    # several more copies of the app, which don't fit in 512 MB.
    assert_match(/solid_queue_mode :async/, puma_config)
    # Puma reads WEB_CONCURRENCY itself, and "1" means a manager plus one worker.
    assert_equal "0", web_env["WEB_CONCURRENCY"], "only 0 runs Puma as a single process"
  end

  # One process shares one pool between everything that talks to the database.
  # Too small a pool shows up as random ConnectionTimeoutErrors under load.
  test "the connection pool covers web, live updates and jobs together" do
    queue   = YAML.load(ERB.new(Rails.root.join("config/queue.yml").read).result, aliases: true)["production"]
    workers = queue["workers"].sum { |worker| worker["threads"] + 1 } # + its poller
    cable   = ActionCable::Server::Configuration.new.worker_pool_size
    others  = queue["dispatchers"].size + 2 # + the scheduler and the supervisor
    needed  = web_env["RAILS_MAX_THREADS"].to_i + cable + workers + others

    assert_operator web_env["DB_POOL"].to_i, :>=, needed
    assert_match(/ENV\.fetch\("DB_POOL"\)/, Rails.root.join("config/database.yml").read)
  end

  # The postgresql adapter sends each update through NOTIFY, which refuses
  # anything of 8000 bytes or more. One rendered list is several times that, so
  # dragging a card would save and then return a 500. The async adapter has no
  # limit, and reaches everyone because there is only one process (above).
  test "live updates aren't limited to what fits in a Postgres NOTIFY" do
    cable = YAML.load_file(Rails.root.join("config/cable.yml"))["production"]
    assert_equal "async", cable["adapter"]
  end

  test "the mail server is greeted with a real hostname when APP_HOST is left blank" do
    source = Rails.root.join("config/environments/production.rb").read
    domain = source[/^\s*domain:\s*(.+?),?$/, 1]
    blank  = { "SMTP_DOMAIN" => "", "APP_HOST" => "", "RENDER_EXTERNAL_HOSTNAME" => "x.onrender.com" }

    assert_equal "x.onrender.com", eval(domain.gsub("ENV", "blank")) # rubocop:disable Security/Eval
  end

  test "mail goes out on a port the free plan allows" do
    assert web_env["SMTP_PORT"].present?, "unset, it falls back to 587, which Render's free plan blocks"
    assert_not_includes BLOCKED_SMTP_PORTS, web_env["SMTP_PORT"]
  end

  private

  def blueprint
    @blueprint ||= YAML.load_file(Rails.root.join("render.yaml"))
  end

  def web_env
    @web_env ||= blueprint["services"].find { |service| service["type"] == "web" }["envVars"]
                                      .to_h { |var| [var["key"], var["value"]] }
  end

  def puma_config
    Rails.root.join("config/puma.rb").read
  end
end
