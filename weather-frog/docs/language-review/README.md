# Language Animals: review sheets for speakers

Thank you for helping. This folder holds one sheet per language. Each sheet lists every word and sentence a child
can meet in that language, so that someone who speaks it can check it.

## What the app is

Weather Frog is a weather app for young children. A few small animals (frogs, sloths, koalas, pandas, bats, snakes
and birds) act out today's weather. One part of it, Language Animals, uses the same animals to teach first words in
another language: the weather, clothes, colours, numbers, parts of the body, things in nature, simple actions and
greetings. A child sees a picture, the word, and a short sentence such as "The golden frog is wearing a scarf."
The child is about 3 to 8 years old and may not read yet, so a grown-up often reads the words aloud.

## What to check

For each row, please ask yourself:

1. **Is it natural for a child?** Would a parent or a teacher of small children say it this way? If there is a
   simpler or warmer everyday word, please give it.
2. **Is the grammar right?** Look at gender, articles, plurals, verb forms and word order. Some rows are sentence
   patterns with markers such as `{animal}`, `{clothes}`, `{action}` or `{word}`; the app puts a word from the
   sheet in that place. Please check that the sentence still reads correctly whichever animal or word goes in,
   and tell us if it does not (for example, if the verb must change for a feminine animal).
3. **Are the animal names right?** Many of these animals are rare and have no everyday name, so some names are
   plain descriptions ("the golden frog from Panama"). Please say if a real name exists, or if the description
   sounds odd.
4. **Is the sound guide right?** The "sound guide" column is for an English-speaking grown-up who has never heard
   the language. Capital letters mark the strong syllable. Please say if it would lead someone to say the word
   wrongly. For Russian and Hebrew, please also check the "romanised" column.

Please do not change the "section", "id" or "English" columns. They tell us which line you mean.

## How to fill in the sheet

Open the sheet for your language in any spreadsheet program (the file is plain CSV in UTF-8). For each row:

- If the line is fine, write `OK` in **reviewer says OK**.
- If it is not, write the words as they should be in **reviewer's correction**. If the sound guide or the
  romanised spelling is the part that is wrong, say so in the note.
- Use **reviewer's note** for anything else: why, a choice between two words, a regional difference, or a doubt.

You do not have to finish the whole sheet. A sheet with only some rows filled in is still a real help.

## How to send it back

Save the sheet under the same name, keeping it as CSV in UTF-8, and give the filled-in file back to the person
who sent it to you. Nothing else is needed: the three reviewer columns are what we read. If you would like to
be thanked by name in the app's credits, say so, and say how you would like your name written.

Until a language has been read by a speaker, the app tells families so on the Language Animals screen:
"These words have not yet been checked by speakers of (the language). Tell a grown-up if something looks wrong."

## The sheets

| Sheet | Language | Rows | Marked unsure | Checked by a speaker yet? |
|---|---|---|---|---|
| `ar.csv` | Arabic | 214 | 0 | no |
| `arz.csv` | Egyptian Arabic | 223 | 42 | no |
| `bn.csv` | Bengali | 178 | 17 | no |
| `bzj.csv` | Belize Kriol | 176 | 62 | no |
| `de.csv` | German | 178 | 0 | no |
| `en.csv` | English | 171 | 0 | no |
| `es.csv` | Spanish | 171 | 0 | no |
| `fr.csv` | French | 178 | 0 | no |
| `ha.csv` | Hausa | 202 | 72 | no |
| `he.csv` | Hebrew | 212 | 0 | no |
| `hi.csv` | Hindi | 201 | 0 | no |
| `id.csv` | Indonesian | 178 | 10 | no |
| `it.csv` | Italian | 178 | 0 | no |
| `ja.csv` | Japanese | 178 | 15 | no |
| `mr.csv` | Marathi | 191 | 0 | no |
| `pcm.csv` | Nigerian Pidgin | 184 | 54 | no |
| `pt.csv` | Portuguese | 178 | 0 | no |
| `ru.csv` | Russian | 178 | 0 | no |
| `te.csv` | Telugu | 178 | 0 | no |
| `tr.csv` | Turkish | 178 | 0 | no |
| `ur.csv` | Urdu | 195 | 0 | no |
| `vi.csv` | Vietnamese | 178 | 12 | no |
| `zh.csv` | Mandarin Chinese | 178 | 0 | no |

Rows from a language's extra file (praise, short instructions, rhymes and the like) have a section name that
starts with "plus:".

## A note on Belize Kriol

The Kriol in `bzj.csv` was assembled from two books: the *Kriol-Inglish Dikshineri* (the Belize Kriol Project's
dictionary) and the Kriol New Testament, *Di Nyoo Testiment eena Bileez Kriol*. It has **not yet been read by a
Kriol speaker**. Spelling follows the system used in those two books.

Rows with "yes" in **marked unsure** are words or sentences that could not be found in either book and were
put together from parts that could. They are the ones most likely to be wrong, so they come first in the
sheet. If you have little time, please start there. Most of the animals have no traditional Kriol name, so their
names are descriptions built on a Kriol word where one exists; names with no Kriol form were left in English.
In the app, these unsure lines carry a small dotted mark that reads "still being checked".

## For whoever maintains the app

The sheets are made from the app's language files by `web/tools/make_review_sheets.py`. Run it again after the
words change. When a speaker has read a language and the corrections are in, set `"reviewed": true` at the top
of that language's file (both copies) and the notice in the app goes away.
