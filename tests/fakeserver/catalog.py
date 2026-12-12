"""Invented catalogue for the fake Grimmory server: every title, author and text is fictional.

Used to produce screenshots (and to try the plugin) without a real library: no real cover, no real
book, no private data.
"""

# Cover palettes: (top colour, bottom colour, accent)
PALETTES = {
    "ember": ("#8e2a12", "#f2a24b", "#ffe08a"),
    "marrow": ("#0b3954", "#3fa7a3", "#f6e8b1"),
    "tide": ("#5aa9cf", "#f7c6d0", "#ffffff"),
    "night": ("#1b1b3a", "#6a4c93", "#ffd166"),
    "moons": ("#2d3a4a", "#e8d9b5", "#fff4cf"),
    "glass": ("#0d3b66", "#a3c4f3", "#faf0ca"),
    "salt": ("#3d3d3d", "#c9a66b", "#f1ebdd"),
    "forest": ("#1e4d2b", "#9bc53d", "#f4f1bb"),
    "plum": ("#5b2a52", "#e07a5f", "#f4f1de"),
    "sea": ("#14213d", "#fca311", "#e5e5e5"),
    "teal": ("#006d77", "#83c5be", "#edf6f9"),
    "rose": ("#6d1f3a", "#ef8354", "#fbe9d0"),
    "olive": ("#4a5a2a", "#d4a373", "#faedcd"),
    "ink": ("#212529", "#adb5bd", "#f8f9fa"),
    "sand": ("#9c6644", "#ede0d4", "#ffffff"),
}

LIBRARIES = [{"id": 1, "name": "Comics"}, {"id": 2, "name": "Books"}]

# (series, authors, kind, palette, motif, blurb, [volume titles], categories)
SERIES = [
    ("The Ember Road", ["Mara Quill"], "CBX", "ember", "sun",
     "A border town, a debt nobody remembers and a road that only appears after dark. A lantern-lit "
     "fantasy about two couriers crossing a country that is slowly forgetting its own map.",
     ["Ashes of the Border", "The Salt Gate", "A Lantern for Two", "Under the Hollow Hills", "The Last Toll"],
     ["Fantasy", "Adventure", "Comics"]),
    ("Captain Marrow", ["Theo Brandt", "Ila Voss"], "CBX", "marrow", "waves",
     "Captain Marrow has a leaking ship, a loyal crew of four and a talent for arriving just before "
     "trouble. A swashbuckling adventure that sails from the Drowned Market to the edge of the chart.",
     ["Storm Charter", "The Drowned Market", "Ghost Tide", "Black Anchor", "The Cartographer's Debt", "Safe Harbour"],
     ["Adventure", "Humour", "Comics"]),
    ("Little Tide", ["Noor Aziz"], "CBX", "tide", "moon",
     "Three kids, one tide pool and a surprising number of mysteries. A gentle all-ages comic about "
     "curiosity, patience and low tide.",
     ["The Tide Pool Club", "The Moon Snail Mystery", "A Whale Called Ernest", "Message in a Shell"],
     ["Kids", "Mystery", "Comics"]),
    ("Nightwatch Academy", ["J. Corvin"], "CBX", "night", "stars",
     "At Nightwatch Academy the students sleep through the day and keep the city safe after sunset. "
     "Homework is only the second-worst problem.",
     ["First Shift", "The Lamp Thieves", "Rooftop Exams", "The Long Dawn"],
     ["Fantasy", "School", "Comics"]),
    ("Paper Moons", ["Lena Okoro"], "CBX", "moons", "moon",
     "Quiet stories about growing up in a lantern-lit harbour town, folded into pocket-sized chapters.",
     ["Folded Wings", "The Night Ferry", "Paper Moons"],
     ["Slice of life", "Comics"]),
    ("The Glass Meridian Trilogy", ["Ada Hollis"], "EPUB", "glass", "tower",
     "In a city where every clock disagrees, a surveyor is hired to find the line that all of them are "
     "measured from. A slow, luminous trilogy about maps, memory and punctuality.",
     ["The Glass Meridian", "The Salt Archive", "The Quiet Engine"],
     ["Science fiction", "Mystery", "Novel"]),
    ("The Cinder Cycle", ["Rowan Pike"], "EPUB", "salt", "hills",
     "A lighthouse, an abandoned archive and the last two people who remember what was written in it.",
     ["Salt & Cinder", "Cinder & Bone"],
     ["Fantasy", "Novel"]),
]

# (title, author, kind, palette, motif, blurb, categories)
STANDALONE = [
    ("The Lighthouse Keeper's Atlas", "Eleni Marsh", "EPUB", "sea", "tower",
     "A keeper draws the coast he can see from one window, year after year, and slowly learns "
     "everything the coast cannot say.", ["Novel", "Historical"]),
    ("A Quiet Orbit", "Tomas Reyes", "EPUB", "ink", "stars",
     "Six months alone on a small station, one radio and a neighbour who only answers in prime numbers.",
     ["Science fiction", "Novel"]),
    ("Fieldnotes from a Small Planet", "Iris Calder", "EPUB", "forest", "hills",
     "Essays written between a garden, a hill and a telescope, on paying attention to very ordinary things.",
     ["Essays", "Nature"]),
    ("The Cartographer's Apprentice", "Ada Hollis", "EPUB", "olive", "sun",
     "An apprentice inherits a half-drawn map and the nagging feeling that the country on it is shrinking.",
     ["Fantasy", "Novel"]),
    ("Winter at Hollow Creek", "Mara Quill", "EPUB", "teal", "hills",
     "One snowed-in village, eleven neighbours and a single working oven. A cosy, slightly sinister novel.",
     ["Novel", "Mystery"]),
    ("The Clockmaker's Daughter", "Rowan Pike", "EPUB", "rose", "moon",
     "She repairs the town's clocks at night, and every morning one of them is running a minute ahead.",
     ["Fantasy", "Novel"]),
    ("Letters to a Young Gardener", "Iris Calder", "EPUB", "plum", "sun",
     "Short, kind letters about soil, patience and starting again every spring.", ["Essays", "Nature"]),
    ("Orchard of Salt", "Eleni Marsh", "EPUB", "sand", "waves",
     "On a salt-bitten island an orchard refuses to die, and the family that tends it refuses to explain why.",
     ["Novel", "Family"]),
    ("Practical Bookbinding", "Hugo Lenz", "PDF", "ink", "none",
     "A hands-on guide to sewing, gluing and pressing your own books, with patterns for six simple bindings.",
     ["Crafts", "Reference"]),
    ("A Field Guide to Lichens", "Iris Calder", "PDF", "forest", "none",
     "Sixty common lichens, how to tell them apart and where to look for them. Pocket-friendly.",
     ["Nature", "Reference"]),
]

# Reading state: (series or title, volume) -> (status, percent)
STATE = {
    ("The Ember Road", 1): ("READ", 100),
    ("The Ember Road", 2): ("READ", 100),
    ("The Ember Road", 3): ("READING", 64),
    ("Captain Marrow", 1): ("READ", 100),
    ("Captain Marrow", 2): ("READING", 22),
    ("Little Tide", 1): ("READING", 88),
    ("Little Tide", 2): ("READ", 100),
    ("The Glass Meridian Trilogy", 1): ("READING", 41),
    ("The Cinder Cycle", 1): ("READING", 35),
    ("A Quiet Orbit", None): ("READING", 7),
    ("Fieldnotes from a Small Planet", None): ("READ", 100),
}

# Most recently read first
LAST_READ_ORDER = [
    ("The Glass Meridian Trilogy", 1), ("The Ember Road", 3), ("Captain Marrow", 2), ("Little Tide", 1),
    ("The Cinder Cycle", 1), ("A Quiet Orbit", None),
]

SHELVES = [
    {"id": 1, "name": "Favourites", "titles": ["The Glass Meridian Trilogy", "The Ember Road", "The Lighthouse Keeper's Atlas"]},
    {"id": 2, "name": "To read", "titles": ["Winter at Hollow Creek", "Orchard of Salt", "Nightwatch Academy", "Paper Moons"]},
    {"id": 3, "name": "Weekend", "titles": ["Little Tide", "Letters to a Young Gardener"]},
]
MAGIC_SHELVES = [
    {"id": 101, "name": "Unread comics", "rule": "unread_comics"},
]

CHAPTERS = [
    ("The Lamp Room", [
        "The lamp room was smaller than he had been promised and brighter than he had feared. In the first "
        "week he learned the names of the winds, and in the second he learned which of them were lying.",
        "Every evening he drew the coast. Not the coast of the charts, which was a polite fiction, but the "
        "coast he could see from the one window that did not fog: a line of black rock, a line of white "
        "water, and a line of something in between that he could not yet name.",
        "By the end of the month the atlas had eleven pages and the tea had run out. He decided that was a "
        "fair exchange, and pinned the first page above the stove where the damp could not reach it.",
        "The supply boat came every second Tuesday, or every third, depending on who was asked. The "
        "boatman never said which he believed. He unloaded the crates, accepted a mug of what was left "
        "of the tea, and looked at the atlas with the carefulness of someone defusing it.",
        "\"You draw it wrong,\" he said at last, pleasantly. \"The rocks are not where you put them.\" "
        "\"Then they have moved,\" said the keeper, and went on drawing.",
    ]),
    ("Weather Reports", [
        "The radio gave the weather in a voice that had clearly given up on it. Tomorrow would be fair, it "
        "said, with a chance of everything else.",
        "He wrote the forecast in the margin of the day's page, then wrote what actually happened beside "
        "it. The two columns agreed on Tuesdays and on nothing else.",
        "At night the beam swept the water in slow, patient arcs, and he found that counting them was "
        "better than counting sheep, mainly because the sheep had never once been right about the tide.",
        "In the third week a fog came in that did not behave like fog. It stood at the foot of the rock "
        "and waited, politely, like a guest who has been told to arrive at eight and is in no hurry to "
        "be early or late.",
        "He kept the lamp burning until it left. In the morning there was salt on every window and a "
        "single line in the atlas that he did not remember drawing.",
    ]),
    ("The Visitor", [
        "The boat came on a Thursday, which was already suspicious. It carried one passenger, two crates "
        "and a letter addressed to someone who had left the lighthouse forty years earlier.",
        "He read it twice, folded it into the atlas and put the kettle on. Whatever was coming, it was "
        "going to need tea, and he had been saving the last of the good leaves for exactly this kind of "
        "unreasonable day.",
        "The passenger turned out to be a surveyor with a very small hat and a very large theodolite. She "
        "set it up on the gallery without asking and spent an hour squinting at the horizon, then at the "
        "keeper, then at the horizon again.",
        "\"Your coast is eleven metres too long,\" she announced. \"I would like to know where you "
        "are keeping the rest.\"",
        "He offered her tea. It seemed the only honest answer available.",
    ]),
    ("Eleven Metres", [
        "They measured the gallery first, because it was the only part of the lighthouse that everyone "
        "agreed on. It came out at four paces, which the surveyor wrote down as three point nine two "
        "metres and the keeper wrote down as four paces.",
        "By evening they had argued about the tower, the stairs, the cistern and a cupboard that neither "
        "of them could find a second time. The theodolite sat on its tripod like a patient bird.",
        "\"The error is always the same,\" she said, turning a brass screw by a hair. \"Eleven metres. "
        "It does not grow or shrink. A mistake does not behave like that. A place does.\"",
        "The keeper said that places were usually quite well-behaved where he came from. She asked where "
        "that was, and he found, to his considerable surprise, that he could not remember the name.",
        "They ate soup in the lamp room and watched the beam walk out across the water and come back "
        "carrying nothing, as it had every night for a hundred and four years.",
    ]),
    ("The Cupboard", [
        "In the morning the cupboard was exactly where he had left it, which he found more alarming than "
        "if it had moved. It stood at the turn of the stairs, painted the same grey as the wall, and had "
        "a door that opened inwards for no reason.",
        "Inside were eleven shelves, and on each shelf an atlas. They were bound in the same dull cloth as "
        "his own. They were drawn in the same careful hand. The coast in the first one was a little "
        "shorter than the coast in the last.",
        "He took down the nearest and turned to the final page. There was a date, forty years old, and a "
        "line of writing that said only: do not let the surveyor finish.",
        "He put the atlas back, closed the door, and went upstairs to make tea. His hands, he noted with "
        "professional interest, were not quite steady.",
        "The surveyor was on the gallery again, squinting at the horizon. It had not moved. She did not "
        "look round when he handed her the mug.",
    ]),
    ("Low Tide", [
        "The sea went out further than it had any right to. By noon the rocks stood in a wide grey "
        "plain, and a path lay across it that nobody had mentioned, pale and straight and wet.",
        "\"There,\" said the surveyor, very quietly. \"That is where the rest of your coast has been.\"",
        "They walked out together with a lantern they did not need and a rope they did not trust. Behind "
        "them the lighthouse grew smaller and, for the first time in his life, looked like a building and "
        "not like a place he lived.",
        "At the end of the path was a second lighthouse, identical to the first, with its lamp dark and "
        "its door open. On the step sat a man with a very small hat, drawing the coast.",
        "He looked up and smiled the apologetic smile of someone who has been waiting a long time for "
        "company. \"You are late,\" he said. \"Come in. The tea has gone cold, but I kept the good leaves.\"",
    ]),
]
