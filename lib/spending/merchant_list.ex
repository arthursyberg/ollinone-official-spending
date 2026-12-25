defmodule Spending.MerchantList do
  @moduledoc """
  The merchants that Spending knows from the start, by the `key` of a ready-made
  Category. Written in lower case, without apostrophes and with spaces for other
  signs, as `words/1` makes them.
  """

  # Sure when a name begins with it.
  @known %{
    "rent_or_mortgage" => ["rocket mortgage", "mr cooper", "pennymac", "freedom mortgage"],
    "home_repairs" => [
      "home depot",
      "the home depot",
      "lowes",
      "ace hardware",
      "menards",
      "true value",
      "harbor freight",
      "sherwin williams"
    ],
    "furniture" => ["ikea", "wayfair", "ashley furniture", "west elm", "pottery barn"],
    "groceries" => [
      "whole foods",
      "wholefds",
      "trader joes",
      "trader joe s",
      "kroger",
      "safeway",
      "publix",
      "aldi",
      "lidl",
      "wegmans",
      "h e b",
      "heb",
      "food lion",
      "giant eagle",
      "stop shop",
      "shoprite",
      "meijer",
      "albertsons",
      "sprouts farmers",
      "winco",
      "winn dixie",
      "harris teeter",
      "hy vee",
      "ralphs",
      "vons",
      "fred meyer",
      "costco whse",
      "costco",
      "instacart",
      "loblaws",
      "sobeys"
    ],
    "charity" => ["red cross", "unicef", "gofundme", "salvation army", "doctors without borders"],
    "fuel" => [
      "shell oil",
      "shell service",
      "exxon",
      "exxonmobil",
      "mobil",
      "chevron",
      "texaco",
      "bp",
      "marathon petro",
      "valero",
      "sunoco",
      "speedway",
      "circle k",
      "phillips 66",
      "conoco",
      "costco gas",
      "arco",
      "quiktrip",
      "wawa",
      "sheetz",
      "petro canada",
      "chargepoint",
      "tesla supercharger",
      "electrify america"
    ],
    "parking" => ["parkmobile", "paybyphone", "spothero", "parkwhiz", "sp plus parking"],
    "car_repairs" => [
      "autozone",
      "jiffy lube",
      "oreilly auto",
      "advance auto parts",
      "napa auto",
      "pep boys",
      "firestone",
      "discount tire",
      "valvoline",
      "midas"
    ],
    "restaurants" => [
      "mcdonalds",
      "burger king",
      "wendys",
      "chipotle",
      "taco bell",
      "chick fil a",
      "subway",
      "panera",
      "panera bread",
      "five guys",
      "shake shack",
      "in n out",
      "kfc",
      "popeyes",
      "olive garden",
      "applebees",
      "ihop",
      "dennys",
      "sweetgreen",
      "panda express",
      "texas roadhouse",
      "cheesecake factory",
      "buffalo wild wings",
      "waffle house",
      "cracker barrel"
    ],
    "coffee" => [
      "starbucks",
      "dunkin",
      "blue bottle",
      "peets",
      "dutch bros",
      "tim hortons",
      "philz",
      "caribou coffee"
    ],
    "takeaway" => [
      "doordash",
      "uber eats",
      "ubereats",
      "grubhub",
      "postmates",
      "seamless",
      "dominos",
      "pizza hut",
      "papa johns",
      "little caesars"
    ],
    "electricity" => [
      "con edison",
      "coned",
      "duke energy",
      "pg e",
      "pacific gas",
      "southern california edison",
      "comed",
      "dominion energy",
      "georgia power",
      "florida power light",
      "xcel energy",
      "national grid"
    ],
    "internet" => ["comcast", "xfinity", "spectrum", "cox comm", "optimum", "frontier comm"],
    "phone" => [
      "verizon",
      "vzwrlss",
      "at t",
      "t mobile",
      "tmobile",
      "mint mobile",
      "cricket wireless",
      "google fi",
      "boost mobile"
    ],
    "public_transport" => [
      "uber",
      "uber trip",
      "lyft",
      "mta",
      "nyct",
      "bart",
      "clipper",
      "wmata",
      "mbta",
      "cta",
      "septa",
      "amtrak",
      "caltrain",
      "metro north",
      "nj transit",
      "greyhound"
    ],
    "shopping" => [
      "amazon",
      "amzn",
      "ebay",
      "etsy",
      "dollar tree",
      "dollar general",
      "family dollar",
      "marshalls",
      "tj maxx",
      "tjmaxx",
      "macys",
      "kohls",
      "nordstrom",
      "bed bath beyond",
      "sephora",
      "ulta"
    ],
    "clothes" => [
      "old navy",
      "h m",
      "zara",
      "uniqlo",
      "nike",
      "adidas",
      "lululemon",
      "levis",
      "foot locker",
      "banana republic",
      "ross stores",
      "burlington stores"
    ],
    "electronics" => ["best buy", "apple store", "micro center", "newegg", "b h photo"],
    "flights" => [
      "delta air",
      "united airlines",
      "american airlines",
      "southwest airlines",
      "southwes",
      "jetblue",
      "alaska air",
      "spirit airl",
      "frontier airlines",
      "air canada",
      "british airways",
      "lufthansa"
    ],
    "hotels" => [
      "marriott",
      "hilton",
      "hyatt",
      "holiday inn",
      "hampton inn",
      "best western",
      "airbnb",
      "vrbo",
      "booking com",
      "motel 6",
      "sheraton"
    ],
    "travel" => ["expedia", "priceline", "hertz", "avis", "enterprise rent", "budget rent a car"],
    "doctor" => ["quest diagnostics", "labcorp", "kaiser permanente", "zocdoc", "onemedical"],
    "pharmacy" => ["cvs", "walgreens", "rite aid", "duane reade", "shoppers drug mart"],
    "fitness" => [
      "planet fitness",
      "equinox",
      "24 hour fitness",
      "la fitness",
      "orangetheory",
      "crossfit",
      "peloton",
      "classpass",
      "ymca",
      "strava"
    ],
    "childcare" => ["kindercare", "bright horizons", "care com"],
    "school" => ["coursera", "udemy", "chegg", "duolingo"],
    "pets" => ["petsmart", "petco", "chewy", "chewy com", "rover com", "banfield"],
    "streaming" => [
      "netflix",
      "spotify",
      "hulu",
      "disney plus",
      "disneyplus",
      "hbo max",
      "max com",
      "paramount plus",
      "peacock tv",
      "amazon prime video",
      "prime video",
      "apple music",
      "youtube premium",
      "youtubepremium",
      "google youtube",
      "youtube tv",
      "audible",
      "sling tv",
      "crunchyroll",
      "siriusxm",
      "pandora"
    ],
    "events" => [
      "ticketmaster",
      "stubhub",
      "eventbrite",
      "seatgeek",
      "amc theatres",
      "amc",
      "regal cinemas",
      "cinemark",
      "fandango",
      "axs"
    ],
    "books" => ["barnes noble", "amazon kindle", "kindle", "bookshop org", "half price books"],
    "hobbies" => [
      "michaels stores",
      "hobby lobby",
      "joann",
      "guitar center",
      "rei",
      "rei com",
      "dicks sporting goods",
      "steam games",
      "steamgames com",
      "nintendo",
      "playstation",
      "xbox",
      "gamestop"
    ],
    "bank_fees" => [
      "overdraft fee",
      "monthly service fee",
      "monthly maintenance fee",
      "foreign transaction fee",
      "atm fee",
      "late fee",
      "annual fee",
      "annual membership fee",
      "wire fee",
      "interest charge",
      "interest charged",
      "interest charge on purchases",
      "purchase interest charge"
    ],
    "taxes" => ["irs", "irs usataxpymt", "franchise tax board", "turbotax", "h r block"],
    "insurance" => [
      "geico",
      "state farm",
      "allstate",
      "progressive ins",
      "progressive insurance",
      "liberty mutual",
      "usaa insurance",
      "farmers ins",
      "nationwide ins",
      "lemonade insurance",
      "metlife"
    ]
  }

  # Words that only make it likely, and shops that sell a bit of everything.
  @likely %{
    "rent_or_mortgage" => ~w(rent mortgage apartments realty),
    "home_repairs" => ~w(hardware plumbing plumber roofing lumber),
    "furniture" => ~w(furniture mattress),
    "groceries" => ~w(grocery groceries supermarket market foods walmart target butcher),
    "presents" => ~w(florist flowers gifts),
    "charity" => ~w(donation charity foundation church),
    "fuel" => ~w(shell fuel gas gasoline petrol),
    "parking" => ~w(parking garage),
    "car_repairs" => ["auto repair", "car wash", "tire", "tires"],
    "eating_out" => ~w(bakery bar pub brewery),
    "restaurants" =>
      ~w(restaurant diner grill kitchen bistro pizza pizzeria sushi taqueria burger burgers bbq
         ramen noodle steakhouse cantina trattoria deli),
    "coffee" => ~w(coffee cafe café espresso roasters),
    "electricity" => ~w(electric energy power),
    "utilities" => ~w(utility utilities sewer),
    "water" => ~w(water),
    "internet" => ~w(broadband internet),
    "phone" => ~w(wireless mobile),
    "public_transport" => ~w(transit metro taxi cab rail railway),
    "shopping" => ~w(boutique outlet mall),
    "clothes" => ~w(clothing apparel shoes gap),
    "electronics" => ~w(electronics computer computers),
    "flights" => ~w(airlines airline airways delta),
    "hotels" => ~w(hotel hotels motel inn resort hostel),
    "travel" => ~w(travel),
    "doctor" => ~w(medical dental dentist clinic hospital doctor orthodontics optometry),
    "pharmacy" => ~w(pharmacy drugstore),
    "fitness" => ~w(gym fitness yoga pilates),
    "childcare" => ~w(daycare childcare preschool),
    "school" => ~w(school tuition university college),
    "pets" => ~w(veterinary vet pet pets),
    "streaming" => ["apple com bill"],
    "events" => ~w(cinema theatre theater theatres museum tickets concert),
    "books" => ~w(books bookstore),
    "bank_fees" => ~w(fee fees),
    "taxes" => ~w(tax taxes),
    "insurance" => ~w(insurance)
  }

  # Only for a Credit, wherever they are in the text.
  @paid %{
    "paycheck" => ["payroll", "direct dep", "direct deposit", "dir dep", "salary", "paycheck"],
    "interest" => [
      "interest paid",
      "interest payment",
      "interest earned",
      "interest credit",
      "dividend"
    ]
  }

  by_words = fn list ->
    for {key, texts} <- list, text <- texts, into: %{}, do: {String.split(text), key}
  end

  @known_words by_words.(@known)
  @likely_words by_words.(@likely)
  @paid_words by_words.(@paid)
  @longest [@known_words, @likely_words, @paid_words]
           |> Enum.flat_map(&Map.keys/1)
           |> Enum.map(&length/1)
           |> Enum.max()

  @doc """
  The key of a Category, and whether that is `:sure` or `:unsure`, for a
  Transaction's readable `name`, bank's `description` and `amount`. Nil if
  nothing in them is known.
  """
  @spec category(%{name: String.t(), description: String.t(), amount: Decimal.t()}) ::
          {String.t(), :sure | :unsure} | nil
  def category(%{name: name, description: description, amount: amount}) do
    name = words(name)
    all = [name, words(description)]

    cond do
      key = Decimal.positive?(amount) && anywhere(all, @paid_words) -> {key, :sure}
      key = first(name, @known_words) -> {key, :sure}
      key = anywhere(all, @known_words) || anywhere(all, @likely_words) -> {key, :unsure}
      true -> nil
    end
  end

  defp words(text) do
    text
    |> String.downcase()
    |> String.replace(~r/['’]/u, "")
    |> String.split(~r/[^\p{L}\p{N}]+/u, trim: true)
  end

  # What it begins with, the longest first: "Costco Gas" isn't groceries.
  defp first(words, list),
    do: Enum.find_value(@longest..1//-1, &list[Enum.take(words, &1)])

  defp anywhere(texts, list) do
    Enum.find_value(texts, fn words ->
      Enum.find_value(0..length(words), &(words |> Enum.drop(&1) |> first(list)))
    end)
  end
end
