defmodule Spending.Repo.Migrations.SpeedUpHidden do
  use Ecto.Migration

  # `find_hidden_transactions()` looked through all Transfers again for each Hidden
  # Transaction, which took seconds with ten years of them. Now it does so once.
  #
  # This changes only that in it, and leaves whatever else is in it by now.
  @slow "EXISTS (SELECT FROM transfers x WHERE x.transaction_id = t.id) AS moved"
  @quick "t.id IN (SELECT x.transaction_id FROM transfers x) AS moved"

  def up, do: change(@slow, @quick)
  def down, do: change(@quick, @slow)

  defp change(from, to) do
    execute """
    DO $do$
    DECLARE definition text := pg_get_functiondef('find_hidden_transactions()'::regprocedure);
    BEGIN
      IF strpos(definition, '#{from}') = 0 THEN
        RAISE 'find_hidden_transactions() is not as this migration knows it';
      END IF;
      EXECUTE replace(definition, '#{from}', '#{to}');
    END
    $do$
    """
  end
end
