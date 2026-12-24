# Language Animals: open questions

Two reviewers per language checked the words, and a third settled their differences. The corrections they were
sure of are already in the app (`web/tools/apply_lang_fixes.py` applied the lists in `web/data/lang/fixes/`).

This page holds what is left: points that need the owner's choice or a native speaker's ear. Nothing here has been
changed. Each point says what the question is and what the choices are. The full notes are in the "doubts" list of
`web/data/lang/fixes/<code>.json`.

Many points ask for a change to the English line (`en`) of a word. The correction lists could not carry those, so
they wait here.

## All languages

1. **The leaf umbrella.** "The frog is wearing a leaf umbrella" is wrong in English and odd in most of the other
   languages: you hold an umbrella, you do not wear it. Choose one:
   (a) change the sentence to "{animal} has {clothes}" for all ten clothes words, in every language; or
   (b) keep "is wearing" and add a second sentence, "is holding", used for the umbrella only (needs code and a new
   line in each language file).
   Italian is already changed to "porta", which works for all ten words.
2. **Legs.** The word taught for "the legs" is the animal word in Spanish (las patas), Portuguese (as patas),
   French (les pattes), Italian (le zampe) and Russian (лапы, which means paws). It is rude or jokey when said of a
   person. Should the English line say "the legs (of an animal)", or "the paws" for Russian?
3. **A key for the sound guides.** The guides for Spanish, Portuguese, Italian, French, Hebrew and Russian keep the
   language's own vowel letters, so a grown-up may read "DIES", "PIE-dra", "SEI", "SIN" or "ha-PE" as English
   words. The reviewers did not agree on new spellings. Choose one: (a) show one line of help beside the guide
   ("a = ah, e = eh, i = ee, o = oh, u = oo"; for French "in AN, AHN, OHN, UHN the n is not sounded"), or
   (b) pay for one full respelling pass per language.
4. **"Jump!" and "hops".** The command "Jump!" is tied to the word card "hops", so two different words stand for
   one action. Rename the command "Hop!" (and "hop again" in the counting chant) in every language, or leave it?
5. **Feminine forms.** French, Italian and Russian colours are taught in the masculine form only. This is fine
   today. It must be settled before any sentence such as "{animal} is {colour}" is added.
6. **The "plus" files.** Only English has one (`en.plus.json`). The other seven languages have no praise lines,
   prompts, commands or chant yet, so none were reviewed.

## English

7. **Weather sentences.** Both reviewers prefer "It is stormy." and "It is a clear night." to the current lines,
   to match "It is sunny / cloudy / windy". The current lines are correct. Change them?
8. **"Well done!"** sounds British or formal to American children. Change to "Great job!"?
9. **"a nightcap"** also means a bedtime drink to adults. Keep it, or use "a sleeping cap"?
10. **Two animal names.** "Santa Catarina's guinea pig" is the only name without "the"; "the Nouns' glass frog" is
    the only possessive name with it. Make them match, and which way?
11. **Sound notes.** The note for "th" covers only the quiet sound of "three", but every card starts with "the",
    where th buzzes. The silent-e note has taught exceptions (one, some, gloves). Add a line for each?
12. **British English lines.** Six entries have a British `en` beside an American word (grey / gray, Colours /
    Colors, woolly hat / winter hat, golden / gold). The app no longer shows `en` when English is the language
    being learned, so nothing wrong is on screen. Tidy the file anyway? The praise line "Good job!" still has
    `en` "Good try!".

## Spanish

13. **Rock.** "la piedra" means stone. "la roca" fits the English and the picture better. Change it?
14. **Brown.** "café" is right for Mexico, Central America, Colombia and Chile; Argentina, Peru and Venezuela say
    "marrón". Which region is the app for?
15. **Orange and pink.** "anaranjado" and "rosado" are correct; "naranja" and "rosa" are as common and shorter.
16. **Weather.** "El tiempo" also means "time". Everyday Latin American speech often says "El clima".
17. **Slang.** "el pico" (beak) is rude slang in Chile, and "la cola" (tail) is a mild word for "bottom" in
    Argentina and Chile. They are the standard words. Keep them?
18. **Animal names** with no settled Spanish name: the San Francisco garter snake ("jarretera" is a word no child
    knows), the Santa Catarina guinea pig ("cuy" is the Andean word) and the blue-sided leaf frog.

## Portuguese

19. **Thank you.** A boy says "obrigado" and a girl says "obrigada". The app teaches "obrigado" only. A slashed
    pair "obrigado / obrigada" would break the speaking and spelling games. Choose: keep it and add a note for the
    grown-up, or add a feminine form the app can show.
20. **Clear night.** Both reviewers prefer "O céu está limpo." ("The sky is clear.", say "u SEU es-TA LIN-pu")
    because "A noite está limpa." can read as "the night is clean". The English line must change with it.
21. **Tail.** "o rabo" is the everyday Brazilian word but can mean "bottom"; "a cauda" is the school word.
22. **The golden frog** is a toad. "o sapo-dourado do Panamá" would match the harlequin "sapo"; "rã" is also used.
23. **Sun hat.** "chapéu de sol" can also mean a parasol. "um chapéu de palha" if the drawing is a straw hat?
24. **Animal names** with no settled Portuguese name: the San Francisco garter snake ("São Francisco" suggests the
    Brazilian river), the Nouns glass frog, the Santa Catarina guinea pig ("o preá-de-moleques-do-sul" is the
    Brazilian name) and the Round Island boa ("Ilha Round" or "Ilha Redonda").

## French

25. **"salut"** is taught as "hello". It is the informal "hi" (and also "bye"). Both reviewers want the English
    changed to "hi".
26. **"bonjour"** is taught as "good morning". It is the all-day "hello". Change the English to "hello"?
27. **"se suspend"** (hangs) is correct but bookish. One reviewer prefers "s'accroche", which means "clings".
28. **Brown.** "marron" is France; "brun" is Canada, Belgium and Switzerland. The file lists a Canadian voice.
29. **Gender hidden by l'.** "l'étoile, l'orage, l'arc-en-ciel, l'arbre, l'île" do not show their gender. Use
    "une étoile / un orage ..." or add an (m) / (f) mark on the card?
30. **"s'il te plaît"** is the form for a child or a friend; to a grown-up it is "s'il vous plaît". Add a note?
31. **The Guam kingfisher.** The official French name is thought to be "martin-chasseur cannelle"; nobody could
    check it. "martin-chasseur de Guam" is clearer for a child.
32. **Smaller points of taste:** "cobaye" or "cochon d'Inde"; "Très bien !" or "Bravo !".

## Italian

33. **The leaf umbrella's name.** Both reviewers prefer "un ombrello di foglie" to "un ombrello di foglia", but
    the picture shows one leaf. Someone who knows the picture should choose, or use "una foglia per ombrello".
34. **"ciao"** is used when arriving and when leaving. Should the English say "hello / bye"?
35. **The Hawaiian crow's sound guide** "a-UAI" is hard to read. The reviewers offered "a-UA-i" and "a-WAI".
36. **Place names.** "il panda di Qinling" reads like a town ("del Qinling" or "dei monti Qinling"?);
    "il koala del Victoria" or "dello stato di Victoria"?
37. **Weather.** "Il tempo" also means time; "Il meteo" is the other choice.

## Russian

38. **"Is wearing".** The Russian sentence means "is getting dressed: here is ...". The true sentence,
    "{animal} носит {clothes}", needs a second form for two words (шляпу, шапку) that the file does not store.
    Add those forms and switch, or change the English line to match?
39. **Sound guide policy.** Only guides that spelled a wrong English word were fixed. One decision is still open
    for the whole file: write stressed и as "ee", у as "oo", soft е as "ye", and show unstressed о as "a"?
40. **The Santa Catarina guinea pig** can read as "Saint Catarina's guinea pig". Add "из" ("from")? The same
    question for three glass frogs.
41. **Smaller points of taste:** "шляпа" or "панамка" for a child's sun hat; "пока" as the child's "bye"; the group
    name "Приветствия" also holds please, thank you, yes and no.
42. **Stress marks and the voice.** Check on a real device that the speech voice ignores the stress mark over
    Russian vowels in built sentences.

## Hebrew

43. **"Is wearing".** The Hebrew sentence says "with" ("the frog with a scarf"), and both reviewers want it kept.
    Should the English line become "{animal} with {clothes}."?
44. **Mother koala with her joey** in that sentence gives two "with"s, and it is unclear who has the scarf. Leave
    this animal out of the clothes sentences, or shorten its name to "אִמָּא קוֹאָלָה וְהַגּוּר"?
45. **The frog names.** One reviewer wants the textbook joined form צְפַרְדַּע; the other accepts the everyday
    form in the file. A Hebrew teacher should decide.
46. **The harlequin frog.** "הַמִּשְׁתַּנָּה" sounds close to the word for a urinal. "הַמְגֻוֶּנֶת" (many-coloured)
    was offered. Needs a native speaker's ear.
47. **Guinea pig.** "חֲזִיר יָם" (the word children know, but it says "pig") or the zoo word "שַׁרְקָן"?
48. **Storm.** "סוּפָה" is correct; "סְעָרָה" is the word a young child hears more.
49. **Koala** is masculine in dictionaries, but many children say it as feminine. Add a note for parents?
50. **New South Wales.** The reviewers disagree on the spelling and the Latin letters. Listen once to how the
    voice reads it.
51. **Himalaya.** The spelling was changed to הַהִימָלָאיָה on one reviewer's word and the settler's own knowledge,
    with no lookup. Please confirm.

## Belize Kriol

Checked against the Kriol-Inglish Dikshineri (2009). Nobody who reviewed it speaks Kriol.

52. **Fog.** "di fag" and "Fag deh." are guesses: the dictionary has no word for fog. The word also looks like an
    English slur on screen, and it is marked as sure. Drop fog and foggy for Kriol, or ask a speaker?
53. **Stormy.** "Staam deh." is not in the dictionary; "Ih staami." is ("staami" = stormy). The English line
    would change from "There is a storm." to "It is stormy."
54. **Coat.** The dictionary says "koat" is a suit coat and "jekit" is what you wear in the cold. Use
    "wahn jekit"?
55. **The "sure" marks.** They should become sure for slithers (klaar), the group Nature (naycha) and probably
    orange (hareenj); and not sure for fog, and doubtful for rainbow and stormy. Who may change them?
56. **Frogs are "spring chikin".** This is the dictionary word. A note that it has nothing to do with chickens
    would help teachers.
57. **"yu welkom"** is found only as a welcome to a place, not as the answer to "thank you".
58. **"gud nait"** is also an evening hello, not only a bedtime goodbye.
59. **Sound hints for short "o".** "son" and "ron" carry a hint ("like sun"), but jomp, brong, mongtin, nomba,
    ombrela and welkom do not. A speaker should set one rule.
60. **The two maned sloths** are told apart only by "north" and "south", and neither name says "maned".
61. **"di" + action** means "is climbing", while the English line says "climbs". The Kriol is right; the English
    is loose.

## Found while applying the corrections

62. **Spanish "nada".** "nada" (swims) and "de nada" (you're welcome) are now never offered as rival choices, by
    an `"avoid"` list on the word in `es.json`. Kriol "chree" (three) and "di chree" (the tree) are kept apart the
    same way. Tell us of any other pairs.
63. **English with no voice.** Two rarely seen screens still show the English line as the question when the
    device has no voice at all: the level check's sentence-building round and the last-resort prompt in the
    choice game. With English as the language being learned that line is the answer. Hide it there too?
