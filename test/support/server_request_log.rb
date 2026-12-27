# Records every request the Capybara-run app server receives, so a click that
# "did nothing" (VerifiedInteraction) can say whether its request ever reached
# the server. Kept in memory, last 200, per test process; costs nothing on the
# click path.
require "capybara/server/middleware"

module ServerRequestLog
  LOCK = Mutex.new
  ENTRIES = []

  def self.record(env)
    LOCK.synchronize do
      ENTRIES << [Process.clock_gettime(Process::CLOCK_MONOTONIC), env["REQUEST_METHOD"], env["REQUEST_URI"], env["HTTP_TURBO_FRAME"]]
      ENTRIES.shift while ENTRIES.size > 200
    end
  end

  # Requests received since `since` (a monotonic clock reading).
  def self.since(since)
    LOCK.synchronize { ENTRIES.select { |at, *| at >= since }.map { |_, verb, uri, frame| [verb, uri, frame].compact.join(" ") } }
  end

  module Middleware
    def call(env)
      ServerRequestLog.record(env) unless env["PATH_INFO"] == "/__identify__"
      super
    end
  end
end

Capybara::Server::Middleware.prepend(ServerRequestLog::Middleware)
