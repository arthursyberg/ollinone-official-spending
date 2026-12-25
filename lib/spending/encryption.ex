defmodule Spending.Encryption do
  @moduledoc """
  Encrypts what must not be readable in the database or a backup of it, with a
  key derived from the Hub's secret. `about` ties the result to where it is
  kept, such as a row's id: it can't be read as anything else.
  """
  @version 1

  @spec encrypt(String.t(), String.t()) :: binary
  def encrypt(text, about) do
    nonce = :crypto.strong_rand_bytes(12)

    {encrypted, tag} =
      :crypto.crypto_one_time_aead(:aes_256_gcm, key(), nonce, text, about, true)

    <<@version, nonce::binary, tag::binary, encrypted::binary>>
  end

  @spec decrypt(binary, String.t()) :: {:ok, String.t()} | :error
  def decrypt(<<@version, nonce::binary-12, tag::binary-16, encrypted::binary>>, about) do
    case :crypto.crypto_one_time_aead(:aes_256_gcm, key(), nonce, encrypted, about, tag, false) do
      text when is_binary(text) -> {:ok, text}
      :error -> :error
    end
  end

  def decrypt(_, _), do: :error

  defp key do
    secret = Spending.Instance.current().config.secret
    :crypto.mac(:hmac, :sha256, secret, "simplefin_access_key")
  end
end
