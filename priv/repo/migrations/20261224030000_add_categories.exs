defmodule Spending.Repo.Migrations.AddCategories do
  use Ecto.Migration

  # {key, color, icon, [{key, icon}]}. Their names are in Spending.Category.
  @ready_made [
    {"housing", 1, "house",
     [
       {"rent_or_mortgage", "key"},
       {"home_repairs", "wrench"},
       {"furniture", "lamp"}
     ]},
    {"groceries", 2, "basket", []},
    {"gifts", 3, "gift", [{"presents", "gift"}, {"charity", "heart"}]},
    {"car", 4, "car", [{"fuel", "fuel"}, {"parking", "parking"}, {"car_repairs", "wrench"}]},
    {"eating_out", 5, "fork", [{"restaurants", "fork"}, {"coffee", "cup"}, {"takeaway", "bag"}]},
    {"utilities", 6, "bolt",
     [
       {"electricity", "bolt"},
       {"water", "drop"},
       {"internet", "wifi"},
       {"phone", "phone"}
     ]},
    {"public_transport", 7, "bus", []},
    {"shopping", 1, "bag", [{"clothes", "shirt"}, {"electronics", "screen"}]},
    {"travel", 2, "plane", [{"flights", "plane"}, {"hotels", "bed"}]},
    {"health", 3, "cross", [{"doctor", "cross"}, {"pharmacy", "pill"}, {"fitness", "dumbbell"}]},
    {"family", 4, "people", [{"childcare", "people"}, {"school", "book"}, {"pets", "paw"}]},
    {"income", 5, "coin", [{"paycheck", "briefcase"}, {"interest", "chart"}]},
    {"fun", 6, "star",
     [
       {"streaming", "play"},
       {"events", "ticket"},
       {"books", "book"},
       {"hobbies", "star"}
     ]},
    {"fees_and_taxes", 7, "bank",
     [{"bank_fees", "bank"}, {"taxes", "flag"}, {"insurance", "shield"}]},
    {"other", 7, "dots", []}
  ]

  def change do
    create table(:categories, primary_key: false) do
      add :id, :binary_id, primary_key: true
      # Only a ready-made one has a key, and only one that a User added a name.
      add :key, :text
      add :name, :text
      add :color, :integer, null: false
      add :icon, :text, null: false
      add :parent_id, references(:categories, type: :binary_id, on_delete: :nilify_all)
      # Who added it. It stays when they are deleted.
      add :user_id, references(:users, type: :binary_id, on_delete: :nilify_all)
    end

    create unique_index(:categories, [:key])
    create index(:categories, [:parent_id])
    create index(:categories, [:user_id])

    create constraint(:categories, :key_or_name, check: "(key IS NULL) <> (name IS NULL)")

    create table(:hidden_categories, primary_key: false) do
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all),
        primary_key: true

      add :category_id, references(:categories, type: :binary_id, on_delete: :delete_all),
        primary_key: true
    end

    create table(:transaction_edits, primary_key: false) do
      add :transaction_id,
          references(:transactions, type: :binary_id, on_delete: :delete_all),
          primary_key: true

      # Deleting a Category must first say where its Transactions go.
      add :category_id, references(:categories, type: :binary_id, on_delete: :restrict)
    end

    create index(:transaction_edits, [:category_id])

    for {key, color, icon, subcategories} <- @ready_made do
      add_ready_made(key, color, icon, "NULL")

      for {sub, icon} <- subcategories,
          do: add_ready_made(sub, color, icon, "(SELECT id FROM categories WHERE key = '#{key}')")
    end
  end

  defp add_ready_made(key, color, icon, parent) do
    execute(
      """
      INSERT INTO categories (id, key, color, icon, parent_id)
      VALUES (gen_random_uuid(), '#{key}', #{color}, '#{icon}', #{parent})
      """,
      ""
    )
  end
end
