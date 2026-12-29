# Devise's own sign-up and "Change email or password" pages, closed to the
# shared demo logins (see ApplicationController#protect_demo_account).
class Users::RegistrationsController < Devise::RegistrationsController
  before_action :protect_demo_account, only: %i[edit update destroy]

  protected

  # After "Cancel my account". The home page would send them on to sign in anyway,
  # and what says that it's done would be lost on the way.
  def after_sign_out_path_for(_scope) = new_user_session_path
end
