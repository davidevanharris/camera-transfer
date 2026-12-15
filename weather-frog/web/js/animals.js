// Animals and the hourly roster. roster(day, hour) is copied unchanged from the design demo
// so that it picks the same animals as the iPhone app (Core/Animals.swift).
/* eslint-disable */
export var SPECIES=/*SPECIES*/[{"id": "glass", "kind": "Glass frog", "common": "Fleischmann's glass frog", "latin": "Hyalinobatrachium fleischmanni"}, {"id": "glass-reticulated", "kind": "Glass frog", "common": "Reticulated glass frog", "latin": "Hyalinobatrachium valerioi"}, {"id": "glass-emerald", "kind": "Glass frog", "common": "Emerald glass frog", "latin": "Espadarana prosoblepon"}, {"id": "glass-barehearted", "kind": "Glass frog", "common": "Bare-hearted glass frog", "latin": "Hyalinobatrachium dianae"}, {"id": "sloth-brown", "kind": "Sloth", "common": "Brown-throated sloth", "latin": "Bradypus variegatus"}, {"id": "sloth-hoffmann", "kind": "Sloth", "common": "Hoffmann's two-toed sloth", "latin": "Choloepus hoffmanni"}, {"id": "sloth-pygmy", "kind": "Sloth", "common": "Pygmy three-toed sloth", "latin": "Bradypus pygmaeus"}, {"id": "sloth-maned", "kind": "Sloth", "common": "Maned sloth", "latin": "Bradypus torquatus"}, {"id": "koala-nsw", "kind": "Koala", "common": "Koala (New South Wales)", "latin": "Phascolarctos cinereus"}, {"id": "koala-vic", "kind": "Koala", "common": "Koala (Victoria)", "latin": "Phascolarctos cinereus"}, {"id": "koala-qld", "kind": "Koala", "common": "Koala (Queensland)", "latin": "Phascolarctos cinereus"}, {"id": "koala-joey", "kind": "Koala", "common": "Koala and joey", "latin": "Phascolarctos cinereus"}, {"id": "panda-giant", "kind": "Panda", "common": "Giant panda", "latin": "Ailuropoda melanoleuca"}, {"id": "panda-qinling", "kind": "Panda", "common": "Qinling panda", "latin": "Ailuropoda melanoleuca qinlingensis"}, {"id": "panda-red", "kind": "Panda", "common": "Himalayan red panda", "latin": "Ailurus fulgens"}, {"id": "panda-chinese-red", "kind": "Panda", "common": "Chinese red panda", "latin": "Ailurus styani"}, {"id": "capy-greater", "kind": "Capybara", "common": "Capybara", "latin": "Hydrochoerus hydrochaeris"}, {"id": "capy-lesser", "kind": "Capybara", "common": "Lesser capybara", "latin": "Hydrochoerus isthmius"}, {"id": "capy-rockcavy", "kind": "Capybara", "common": "Rock cavy", "latin": "Kerodon rupestris"}, {"id": "capy-mara", "kind": "Capybara", "common": "Patagonian mara", "latin": "Dolichotis patagonum"}, {"id": "bat-white", "kind": "Bat", "common": "Honduran white bat", "latin": "Ectophylla alba"}, {"id": "bat-flyingfox", "kind": "Bat", "common": "Grey-headed flying fox", "latin": "Pteropus poliocephalus"}, {"id": "bat-painted", "kind": "Bat", "common": "Painted bat", "latin": "Kerivoula picta"}, {"id": "bat-egyptian", "kind": "Bat", "common": "Egyptian fruit bat", "latin": "Rousettus aegyptiacus"}, {"id": "snake-eyelash", "kind": "Snake", "common": "Eyelash viper", "latin": "Bothriechis schlegelii"}, {"id": "snake-emerald", "kind": "Snake", "common": "Emerald tree boa", "latin": "Corallus caninus"}, {"id": "snake-greenpython", "kind": "Snake", "common": "Green tree python", "latin": "Morelia viridis"}, {"id": "snake-corn", "kind": "Snake", "common": "Corn snake", "latin": "Pantherophis guttatus"}, {"id": "redeyed", "kind": "Wildcard", "common": "Red-eyed tree frog", "latin": "Agalychnis callidryas"}, {"id": "strawberry", "kind": "Wildcard", "common": "Strawberry poison frog", "latin": "Oophaga pumilio"}, {"id": "greenblack", "kind": "Wildcard", "common": "Green-and-black poison frog", "latin": "Dendrobates auratus"}, {"id": "golden", "kind": "Wildcard", "common": "Panamanian golden frog", "latin": "Atelopus zeteki"}, {"id": "bluesided", "kind": "Wildcard", "common": "Blue-sided leaf frog", "latin": "Agalychnis annae"}, {"id": "hourglass", "kind": "Wildcard", "common": "Hourglass tree frog", "latin": "Dendropsophus ebraccatus"}, {"id": "golfodulcean", "kind": "Wildcard", "common": "Golfodulcean poison frog", "latin": "Phyllobates vittatus"}]/*END*/;
export var MOOD_ORDER=["sunny","clearNight","cloudy","foggy","rainy","stormy","snowy","windy","hot","cold"];
export var KINDS=["Glass frog","Sloth","Koala","Panda","Capybara","Bat","Snake"];
export function rng(seed){var a=seed>>>0;return function(){a=(a+0x6D2B79F5)>>>0;var t=a;t=Math.imul(t^(t>>>15),t|1);t^=t+Math.imul(t^(t>>>7),t|61);return((t^(t>>>14))>>>0)/4294967296;};}
// Which animals are out in a given hour. day = days since 1970 (local), hour = 0-23.
export function roster(day,hour){
  var r=rng(day*24+hour+7919),n=2+Math.floor(r()*3),out=[];
  var wild=SPECIES.filter(function(s){return s.kind==="Wildcard"});
  var guest=wild.length?wild[day%wild.length]:null;
  // Always take this draw when there is a guest, so the picks match the iPhone app exactly.
  var chance=guest?r():0;
  if(guest&&(hour%3===day%3||chance<0.25))out.push(guest);
  var kinds=KINDS.slice();
  for(var i=kinds.length-1;i>0;i--){var j=Math.floor(r()*(i+1)),t=kinds[i];kinds[i]=kinds[j];kinds[j]=t;}
  kinds.forEach(function(k,ki){
    if(out.length>=n)return;
    var members=SPECIES.filter(function(s){return s.kind===k});
    if(members.length)out.push(members[(day+hour+KINDS.indexOf(k))%members.length]);
  });
  return out;
}

// Days since 1970 in the device's local time, as the demo does.
export function dayNumber(d){return Math.floor((d.getTime()-d.getTimezoneOffset()*6e4)/864e5);}
export function rosterAt(date){return roster(dayNumber(date),date.getHours());}
// The scene is mirrored on alternate hours for variety.
export function isFlipped(date){return (dayNumber(date)+date.getHours())%2===1;}
export function spriteStyle(s,mood){var i=MOOD_ORDER.indexOf(mood);if(i<0)i=0;return 'background-image:url(sprites/'+s.id+'.webp);background-position:'+((i%5)*25)+'% '+(i<5?0:100)+'%';}
// Hook for animal fact cards. Facts must come from a checked source, so none are written here yet.
// Return {text, source, home} for an animal id once real facts exist (source: a title or an https link;
// home: where it lives in the wild). The animal card shows nothing while this is null.
export function factFor(id){return null;}
