// Animal voices: where the web app's list of recordings is (see js/voice.js).
// Set this to null if the site is ever shipped without sounds/index.json: the app then never asks for the file, so a
// missing list is not an error in the browser's console, and every animal only moves when it calls.
// web/tests/test_voice.py (voice_sound_index_flag_matches_the_files) checks that this line and the file agree.
export const SOUND_INDEX = "sounds/index.json";
