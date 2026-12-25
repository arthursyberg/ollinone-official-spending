defmodule SpendingWeb.Gettext do
  @moduledoc "Every text a User reads goes through `gettext/1` and friends. English only for now."
  use Gettext.Backend, otp_app: :spending
end
