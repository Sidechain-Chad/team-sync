# Capybara 3.40's Chrome reset! ends with
#
#   execute_cdp('Storage.clearDataForOrigin', origin: '*', storageTypes: ...)
#
# Chrome 159 (what Selenium Manager resolves to as of 2026-12) rejects the '*'
# wildcard with "invalid argument: * is not a valid URL", so EVERY system test
# errored in teardown, passing or not. This keeps Capybara's intent — wipe
# cookies (and local storage when both clear options are on) between tests —
# by clearing cookies browser-wide and storage for the app server's own origin,
# which is the only origin these tests ever visit.
#
# Delete this file once Capybara ships a fix (check reset! in
# capybara/selenium/driver_specializations/chrome_driver.rb).
require "capybara/selenium/driver"
require "capybara/selenium/driver_specializations/chrome_driver"

module ChromeStorageResetShim
  private

  def execute_cdp(cmd, params = {})
    return super unless cmd == "Storage.clearDataForOrigin" && params[:origin] == "*"

    super("Network.clearBrowserCookies")

    types = params[:storageTypes].to_s.split(",") - ["cookies"]
    server = Capybara.current_session.server
    if types.any? && server
      super(cmd, origin: "http://#{server.host}:#{server.port}", storageTypes: types.join(","))
    end
  end
end

Capybara::Selenium::Driver::ChromeDriver.prepend(ChromeStorageResetShim)
