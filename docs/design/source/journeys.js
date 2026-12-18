const St = (n, t, s) => <Frame name={n+' '+t} flex="col" w={230} h={118} gap={5} p={16} rounded={12} bg="#FFFFFF" stroke="#D9D9D4"><Text size={12} weight={600} color="#63635D" font="SF Pro">{n}</Text><Text w="fill" size={16} weight={600} color="#1A1A18" font="SF Pro" lineHeight={21}>{t}</Text>{s?<Text w="fill" size={12} color="#63635D" font="SF Pro" lineHeight={16}>{s}</Text>:null}</Frame>
const Br = (n, w, f) => <Frame name={n+' '+w} flex="col" w={230} gap={4} p={14} rounded={12} bg="#FBEFE2" stroke="#E7C9A6"><Text size={12} weight={600} color="#8A4500" font="SF Pro">{n}</Text><Text w="fill" size={14} weight={600} color="#1A1A18" font="SF Pro" lineHeight={19}>{w}</Text><Text w="fill" size={12} color="#63635D" font="SF Pro" lineHeight={17}>{f}</Text></Frame>
const Col = (st, brs) => <Frame name="Step" flex="col" w={230} gap={10} items="center">{st}{brs&&brs.length?XI('arrow.down',18,'#B5762F'):null}{brs||null}</Frame>
const Ar = (or) => <Frame name="Then" w={56} h={118} flex="row" items="center" justify="center">{or?X('or',15,'#63635D',600):XI('arrow.right',22,'#1A1A18')}</Frame>
const J = (l, t, s, cols) => { const k=[]; cols.forEach((c,i)=>{ if(i) k.push(Ar(c[2])); k.push(Col(c[0],c[1])) }); return <Frame name={'Journey '+l} flex="col" gap={22}><Frame name="Heading" flex="row" gap={14} items="center"><Frame name="Letter" w={38} h={38} rounded={19} bg="#1A1A18" flex="row" items="center" justify="center">{X(l,17,'#FFE14D',700)}</Frame><Frame name="Text" flex="col" gap={3}>{X(t,24,'#1A1A18',700)}{X(s,15,'#55554F')}</Frame></Frame><Frame name="Steps" flex="row">{k}</Frame></Frame> }
return <Frame name="Journeys" flex="col" p={80} gap={80} bg="#E9E9E6">
{PageTitle('User journeys','Start here. Numbers match the screens on the other pages. White is the normal path; orange is what can go wrong and where it leads.')}
{J('A','From buying to the first transcript','A new customer. About five minutes, plus the model download.',[
 [St('1.1','Buys on the website')],[St('1.2','Gets the key by email','Activate opens the app')],
 [St('1.3','Enters the license'),[Br('1.10','Key is wrong','Fix it and try again'),Br('1.11','On another Mac','Remove it there, then try again'),Br('1.12','No internet','Retries when back online')]],
 [St('1.4 · 1.5','Signs in to Plaud','Once, on Plaud’s page'),[Br('1.14','No key for a pin','Another account, or a key file')]],
 [St('1.6 · 1.7','Connects the pin'),[Br('1.15','Bluetooth refused','Opens System Settings, then continues'),Br('1.16','Pin not found','Try again, or skip to 4.18')]],
 [St('1.8','Picks a speech model','Best accuracy is chosen'),[Br('1.17','Download fails','Retry; recordings still play')]],
 [St('1.9','First recordings copy'),[Br('4.9','Pin was empty','Waits for a first recording')]],
 [St('4.1','Reads the first one','AI is offered here (4.6)')]
])}
{J('B','Every day','The main habit. Nothing to press.',[
 [St('Pin','Records with the pin'),[Br('3.6','Still recording','Syncs when it stops')]],
 [St('3.2','Comes near the Mac','Checked every 15 minutes'),[Br('3.1','Pin isn’t nearby','Stays quiet, tries later'),Br('3.10','Key stopped working','Sign in again (1.4)')]],
 [St('3.3','Recordings copy'),[Br('3.8','Pin moves away','Keeps what it has; rest next time')]],
 [St('3.4 · 4.4','Transcribed on the Mac','The pin is free to go'),[Br('4.5','Transcript fails','Says why; Try Again')]],
 [St('3.5','A notification'),[Br('3.5','Notifications are off','Waiting in the library anyway')]],
 [St('4.1','Reads the notes')]
])}
{J('C','Using a recording','From opening it to acting on it.',[
 [St('4.1','Opens a recording')],
 [St('4.13 · 4.14','Notes are written','By itself, or with one click'),[Br('4.6','AI not set up','Goes to journey D'),Br('4.15','Claude limit or offline','Try later, or use a key')]],
 [St('4.1','Clicks a yellow time','Hears that moment')],
 [St('6.1 to 6.4','Asks a question','Journey I')],
 [St('4.7','Ticks off to-dos','Across all recordings'),[Br('4.19','Nothing to do','Shows an empty list')]],
 [St('4.10 · 4.17','Exports or copies','Also rename (4.21), delete (4.11)')]
])}
{J('D','Setting up AI','Optional. Starts from the card beside a transcript, or from Settings.',[
 [St('4.6','Presses Set Up AI…'),[Br('4.6','Not Now','Card goes away; still in Settings')]],
 [St('5.5','Picks a provider','Codex shows as coming soon')],
 [St('5.4','Claude plan connects'),[Br('5.6','Claude Code missing','Install it, checks again'),Br('5.7','Signed out','Sign in from Terminal'),Br('5.8 · 5.9','Uses an API key','Tested before it’s saved')]],
 [St('5.4','Turns on automatic notes','Off until chosen')],
 [St('4.14','Notes are written')]
])}
{J('E','Finding something from before','Search for the words, or go back to the day.',[
 [St('4.3','Searches'),[Br('4.16','Nothing found','Clear it and browse')]],
 [St('4.3','Opens the matching line')],
 [St('4.8','Opens that day’s digest'),[Br('4.20','Not written yet','Write Digest')],true]
])}
{J('F','Syncing by hand','When waiting 15 minutes is too long.',[
 [St('3.1','Presses Sync Now'),[Br('3.9','Bluetooth is off','Opens Bluetooth settings')]],
 [St('3.2','Connects'),[Br('3.7','Pin not found','Quit the Plaud app, wake the pin')]],
 [St('3.3 · 3.4','Copies and transcribes')],[St('3.1','Up to date')]
])}
{J('G','Moving to a new Mac','One license works on one Mac at a time.',[
 [St('5.2','Saves the key file','Old Mac, optional')],
 [St('5.10 · 5.11','Removes the license','Old Mac. Recordings stay'),[Br('1.11','Old Mac is gone','Remove it on the license page')]],
 [St('Finder','Copies the recordings folder','By hand, if wanted')],
 [St('1.3','Enters the key','New Mac')],
 [St('1.4','Uses the key file','Or signs in to Plaud')],
 [St('1.6','Connects the pin')]
])}
{J('H','Things that happen later','Separate moments, not one path.',[
 [St('3.13 · 5.13','An update is ready')],[St('3.13','Restarts when convenient')],
 [St('5.12','Forgets the pin','If it’s sold or replaced'),[Br('4.18','No pin connected','Finish Setup starts again')],true],
 [St('1.13','License refunded','App locks; files stay'),null,true]
])}
{J('I','Asking about a recording','Type in the box under the notes.',[
 [St('6.1','Clicks the box','Suggestions appear'),[Br('6.12','No transcript yet','Box turns on when it’s done')]],
 [St('6.2','Types and presses Return'),[Br('6.10','AI not set up','Set it up; the question waits')]],
 [St('6.3','Notes side becomes a chat','Claude reads the transcript'),[Br('6.11','Offline or at the limit','Question kept; Try Again'),Br('6.13','Pressed stop','Keeps what was written')]],
 [St('6.4','Reads the answer'),[Br('6.9','Not in the recording','Says so, no guessing')]],
 [St('6.5 · 6.6','Asks more, or checks','Yellow times play the moment')],
 [St('6.7','Switches back to Notes','The chat is saved'),[Br('6.8','Clears the chat','Asks first')]]
])}
{J('J','Opening Settings','Four ways in, all to the same place in the main window.',[
 [St('4.22','Gear in the sidebar','In every main window view')],
 [St('4.23','Mac menu, or ⌘,','While a window is open'),null,true],
 [St('3.1','Gear in the menu bar panel','Opens the main window at Settings'),null,true],
 [St('4.6 · 4.15 · 6.10','A button that needs it','Opens at the right section'),null,true],
 [St('4.24 · 5.1','Settings replace the library'),null,false],[St('4.24','‹ Library or Esc','Back where you were')]
])}
</Frame>
