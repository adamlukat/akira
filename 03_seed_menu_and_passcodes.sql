-- Seed data: the menu, phone ordering switch, delivery settings and the two passcodes.
-- Replace CHANGE_ME_STAFF and CHANGE_ME_MANAGER with your own passcodes (4 or more characters) before running.
-- The live database already has its passcodes set; they are not stored in this file.

insert into app.settings(key, value) values
 ('menu', '[
 {
  "cat": "Ramen",
  "opts": [
   {
    "title": "Add-ons · ₦500 each",
    "multi": true,
    "list": [
     [
      "Sweet corn",
      500
     ],
     [
      "Bell peppers",
      500
     ],
     [
      "Onions",
      500
     ],
     [
      "Spring onion",
      500
     ],
     [
      "Nori",
      500
     ],
     [
      "Crispy onions",
      500
     ],
     [
      "Chilli oil",
      500
     ]
    ]
   },
   {
    "title": "Add-ons · ₦1,000 each",
    "multi": true,
    "list": [
     [
      "Soft egg",
      1000
     ],
     [
      "Extra noodles",
      1000
     ],
     [
      "Mushrooms",
      1000
     ],
     [
      "Cheese",
      1000
     ],
     [
      "Sausages",
      1000
     ]
    ]
   },
   {
    "title": "Add-ons · ₦2,500 each",
    "multi": true,
    "list": [
     [
      "Extra chicken",
      2500
     ],
     [
      "Extra beef",
      2500
     ],
     [
      "Suya beef",
      2500
     ],
     [
      "Grilled prawns",
      2500
     ]
    ]
   }
  ],
  "items": [
   [
    "Akira Shoyu",
    8500
   ],
   [
    "Suya Ramen",
    9500
   ],
   [
    "Spicy Miso Beef",
    9000
   ],
   [
    "Fire Prawn Tantan",
    9500
   ]
  ]
 },
 {
  "cat": "Shawarma",
  "opts": [
   {
    "title": "Extras · +₦1,000 each",
    "multi": true,
    "list": [
     [
      "Cheese",
      1000
     ],
     [
      "Beef sausage",
      1000
     ],
     [
      "Extra beef",
      1000
     ],
     [
      "Extra chicken",
      1000
     ]
    ]
   }
  ],
  "items": [
   [
    "Classic Chicken",
    4500
   ],
   [
    "Classic Beef",
    4500
   ],
   [
    "Akira Mix",
    5500
   ]
  ]
 },
 {
  "cat": "Small plates",
  "items": [
   [
    "Seasoned Fries",
    3500
   ],
   [
    "Loaded Shawarma Fries",
    4500
   ]
  ]
 },
 {
  "cat": "Mocktails",
  "items": [
   [
    "Ember Sunset Daqiri",
    8000
   ],
   [
    "House Chapman",
    7000
   ],
   [
    "Virgin Mojito",
    7000
   ],
   [
    "Passion Cooler",
    7500
   ],
   [
    "Yuzu Lemonade",
    8000
   ]
  ]
 },
 {
  "cat": "Matcha",
  "opts": [
   {
    "title": "Matcha strength",
    "def": "Classic",
    "list": [
     [
      "Light",
      0
     ],
     [
      "Classic",
      0
     ],
     [
      "Strong",
      1000
     ]
    ],
    "label": "matcha"
   },
   {
    "title": "Sweetness",
    "def": "Classic",
    "list": [
     [
      "Light",
      0
     ],
     [
      "Classic",
      0
     ],
     [
      "Strong",
      1000
     ]
    ],
    "label": "sweet"
   }
  ],
  "items": [
   [
    "White Chocolate Matcha",
    9000
   ],
   [
    "Strawberry Matcha",
    9000
   ],
   [
    "Vanilla Matcha",
    9000
   ],
   [
    "Caramel Matcha",
    9000
   ]
  ]
 },
 {
  "cat": "Other",
  "items": [
   [
    "Still water",
    1000
   ],
   [
    "Soft drink",
    2000
   ]
  ]
 }
]'::jsonb),
 ('phone_open', 'true'::jsonb),
 ('delivery', '{"on": true, "fee": 0}'::jsonb),
 ('pass_staff',   jsonb_build_object('hash', extensions.crypt('CHANGE_ME_STAFF',   extensions.gen_salt('bf', 8)))),
 ('pass_manager', jsonb_build_object('hash', extensions.crypt('CHANGE_ME_MANAGER', extensions.gen_salt('bf', 8))))
on conflict (key) do update set value = excluded.value;
