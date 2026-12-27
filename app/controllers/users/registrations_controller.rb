# Devise's own sign-up and "Change email or password" pages, closed to the
# shared demo logins (see ApplicationController#protect_demo_account).
class Users::RegistrationsController < Devise::RegistrationsController
  before_action :protect_demo_account, only: %i[edit update destroy]
end
