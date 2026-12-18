const L = (s, size, c, w, lh, o={}) => { const col=c&&c[0]=='#'?c:op[c||'Ink']; return o.w ? <Text w={o.w} size={size} color={col} weight={w||400} font="SF Pro" lineHeight={lh||'auto'} letterSpacing={o.ls||0} textAlign={o.al||'left'}>{s}</Text> : <Text size={size} color={col} weight={w||400} font="SF Pro" lineHeight={lh||'auto'} letterSpacing={o.ls||0}>{s}</Text> }
const BigBtn = (s, primary, icon) => <Frame name={s} flex="row" h={44} px={20} gap={8} items="center" rounded={10} bg={primary?op.Btn:op.Field} stroke={primary?op.Btn:op.FieldLine}>{icon?I(icon,15,primary?'BtnText':'Ink'):null}{L(s,15,primary?'BtnText':'Ink',600)}</Frame>
const SmallBtn = (s) => <Frame name={s} flex="row" h={32} px={14} items="center" rounded={8} bg={op.Btn}>{L(s,13,'BtnText',600)}</Frame>
const Link = (s, c) => L(s,14,c||'Mid',500)
const Wrap = (name, kids, o={}) => <Frame name={name} flex="col" w="fill" px={120} py={o.py||88} gap={o.gap||40} items={o.center?'center':'start'} bg={o.bg||op.Paper}>{kids}</Frame>
const Eyebrow = (s) => <Frame name="Eyebrow" flex="row" h={28} px={12} gap={8} items="center" rounded={14} bg={op.Side} stroke={op.Line}><Ellipse w={7} h={7} bg={op.Mark} />{L(s,13,'Ink',500)}</Frame>
const H2 = (s, sub) => <Frame name="Heading" flex="col" gap={10} w={760}>{L(s,36,'Ink',700,42,{w:'fill',ls:-0.6})}{sub?L(sub,17,'Mid',400,26,{w:'fill'}):null}</Frame>
const Feat = (icon, t, s) => <Frame name={t} flex="col" grow={1} gap={12}><Frame name="Icon" w={40} h={40} rounded={10} bg={op.Side} flex="row" items="center" justify="center">{I(icon,19,'Ink')}</Frame>{L(t,18,'Ink',600,24,{w:'fill'})}{L(s,15,'Mid',400,23,{w:'fill'})}</Frame>
const StepL = (n, t, s) => <Frame name={'Step '+n} flex="col" grow={1} gap={10} p={24} rounded={14} bg={op.Paper} stroke={op.Line}>{L(n,13,'Mid',600)}{L(t,17,'Ink',600,23,{w:'fill'})}{L(s,14,'Mid',400,21,{w:'fill'})}</Frame>
const Check = (s) => <Frame name={s} flex="row" w="fill" gap={10} items="center">{I('checkmark',13,'Ink')}{L(s,15,'Ink',400,22,{w:'fill'})}</Frame>
const FAQ = (q, a) => <Frame name={q} flex="col" w="fill" gap={8} py={22}>{L(q,18,'Ink',600,25,{w:'fill'})}{L(a,15,'Mid',400,24,{w:'fill'})}</Frame>
const Hr = () => <Rectangle w="fill" h={1} bg={op.Line} />
const TopNav = (here) => <Frame name="Navigation" flex="row" w="fill" h={68} px={120} gap={32} items="center" bg={op.Paper}>{Logo(28)}{L('NotePin',17,'Ink',700)}<Frame name="Space" grow={1} h={1} />{Link('How it works')}{Link('FAQ')}{Link('Changelog',here=='log'?'Ink':'Mid')}<Frame name="GitHub" flex="row" gap={6} items="center">{I('chevron.left.forwardslash.chevron.right',13,'Mid')}{Link('GitHub')}</Frame>{SmallBtn('Buy · $9.99')}</Frame>
const Footer = <Frame name="Footer" flex="col" w="fill" px={120} py={40} gap={14} bg={op.Side}><Frame name="Links" flex="row" w="fill" gap={28} items="center">{Logo(22)}{L('NotePin',14,'Ink',700)}<Frame name="Space" grow={1} h={1} />{Link('Changelog')}{Link('GitHub')}{Link('Privacy')}{Link('License: GPL-3.0')}{Link('Contact')}</Frame>{L('An independent app. Not made by, or affiliated with, Plaud. Plaud and NotePin are trademarks of their owners.',13,'Mid',400,20,{w:'fill'})}</Frame>

const Home = <Frame name="Home page (notepin.app)" flex="col" w={1440} rounded={16} overflow="hidden" bg={op.Paper} stroke={op.Line} shadow="0 20 50 #00000018">
 {TopNav()}
 <Frame name="Hero" flex="col" w="fill" px={120} pt={72} pb={0} gap={26} items="center" bg={op.Paper}>
  {Eyebrow('Open source · Mac app for the Plaud NotePin')}
  <Frame name="H1" flex="col" w={900} gap={0} items="center">{L('Your NotePin recordings,',60,'Ink',700,66,{w:'fill',al:'center',ls:-1.4})}{L('transcribed on your Mac.',60,'Ink',700,66,{w:'fill',al:'center',ls:-1.4})}</Frame>
  {L('Copies recordings straight off the pin over Bluetooth, writes the transcript on your Mac, and keeps every file. No minute limits. No subscription. Nothing uploaded.',19,'Mid',400,29,{w:760,al:'center'})}
  <Frame name="Actions" flex="row" gap={12} pt={6}>{BigBtn('Buy for $9.99',true,'arrow.down.circle')}{BigBtn('Build it free from source',false,'chevron.left.forwardslash.chevron.right')}</Frame>
  {L('One-time purchase · One Mac · macOS 14 or later',13,'Mid',400)}
  <Frame name="Screenshot" flex="col" w={1200} h={600} pt={36} overflow="hidden">{Win(Side({}),Doc(Notes([Sum,Dec,Act,By]),Words(LinesAt(4)),35))}</Frame>
 </Frame>
 <Rectangle w="fill" h={1} bg={op.Line} />
 {Wrap('What it does',[H2('Everything stays on your Mac','The pin records. NotePin does the rest, without the Plaud app open.'),
  <Frame name="Features" flex="row" w="fill" gap={48}>{Feat('arrow.triangle.2.circlepath','Syncs by itself','Every 15 minutes while the pin is near your Mac, over Bluetooth. No phone, no cloud.')}{Feat('waveform','Transcripts with no limits','Whisper runs on your Mac, so a full day of recordings costs nothing and goes nowhere.')}{Feat('text.bubble','Click a line, hear it','Notes and transcript sit side by side. Every line links to the moment it was said.')}{Feat('sparkles','Notes if you want them','Summaries, decisions and to-dos from Claude, using the plan or key you already have. Optional.')}</Frame>])}
 {Wrap('How it works',[H2('Set up in about five minutes'),
  <Frame name="Steps" flex="row" w="fill" gap={20}>{StepL('1','Buy and enter your key','Your license key arrives by email. Paste it in once.')}{StepL('2','Connect your pin','Sign in to Plaud one time so the pin unlocks. After that it works offline.')}{StepL('3','Pick a speech model','A one-time download, from 150 MB to 650 MB.')}{StepL('4','Forget about it','New recordings show up, already transcribed and titled.')}</Frame>],{bg:op.Side})}
 {Wrap('Open source',[<Frame name="Two columns" flex="row" w="fill" gap={64} items="center"><Frame name="Text" flex="col" grow={1} gap={18}>{H2('Open source, and paid for','All the code is on GitHub under GPL-3.0. Read it, change it, or build it yourself for free.')}{L('Buying the signed app saves you the setup, gets you automatic updates, and pays for the work.',17,'Mid',400,26,{w:560})}</Frame>
  <Frame name="Repo card" flex="col" w={460} p={24} gap={14} rounded={14} bg={op.Paper} stroke={op.Line}><Frame name="Top" flex="row" w="fill" gap={8} items="center">{I('chevron.left.forwardslash.chevron.right',15,'Ink')}{L('github.com / … / notepin',15,'Ink',600)}</Frame>{L('Mac and iPhone app for the Plaud NotePin. Bluetooth sync, on-device Whisper.',14,'Mid',400,21,{w:'fill'})}<Frame name="Code" flex="col" w="fill" p={14} gap={6} rounded={9} bg={op.Side}><Text size={13} color={op.Ink} font="SF Mono">git clone …/notepin.git</Text><Text size={13} color={op.Ink} font="SF Mono">cd notepin/apple && xcodegen</Text></Frame><Frame name="Meta" flex="row" gap={18}>{L('GPL-3.0',13,'Mid',500)}{L('Swift',13,'Mid',500)}{L('Latest: 1.0',13,'Mid',500)}</Frame></Frame></Frame>])}
 {Wrap('Price',[<Frame name="Price card" flex="row" w="fill" p={40} gap={56} rounded={18} bg={op.Paper} stroke={op.Line}><Frame name="Left" flex="col" w={420} gap={12}>{L('NotePin for Mac',20,'Ink',600)}<Frame name="Amount" flex="row" gap={10} items="end">{L('$9.99',56,'Ink',700,60,{ls:-1})}{L('once',17,'Mid',400,34)}</Frame>{L('No subscription. No trial: you get your key right after paying.',15,'Mid',400,23,{w:'fill'})}<Frame name="Btn" flex="row" pt={10}>{BigBtn('Buy for $9.99',true)}</Frame>{L('Already bought? Your key is in your purchase email.',13,'Mid')}</Frame>
  <Frame name="Includes" flex="col" grow={1} gap={14} pt={6}>{Check('Unlimited syncing and transcription')}{Check('One Mac. Move it to a new Mac any time')}{Check('All 1.x updates, installed automatically')}{Check('Works offline after setup')}{Check('Claude notes with your own plan or key (optional)')}</Frame></Frame>],{bg:op.Side})}
 {Wrap('FAQ',[H2('Questions'),<Frame name="Questions" flex="col" w={880}>{FAQ('Do I still need the Plaud app?','Only once. During setup you sign in to Plaud so your pin can be unlocked. After that, NotePin copies recordings without the Plaud app or the internet.')}{Hr()}{FAQ('Does my audio leave my Mac?','No. Recordings and transcripts stay on your Mac. If you turn on Claude notes, only the transcript text is sent to Claude, never the audio.')}{Hr()}{FAQ('Can it harm my pin?','It only reads from the pin. It never deletes, formats or updates anything on it.')}{Hr()}{FAQ('Which Plaud devices does it support?','It is built and tested on the original Plaud NotePin. Other Plaud recorders are not supported yet.')}{Hr()}{FAQ('Is it really open source?','Yes. The full source is on GitHub under GPL-3.0. You can build it for free; the $9.99 app is the signed, ready-to-run version.')}{Hr()}{FAQ('Is NotePin made by Plaud?','No. It is an independent app and is not affiliated with Plaud.')}</Frame>])}
 {Footer}
</Frame>

const Entry = (v, d, kids) => <Frame name={'Version '+v} flex="row" w="fill" gap={48} py={32}><Frame name="Version" flex="col" w={180} gap={4}>{L(v,20,'Ink',700)}{L(d,14,'Mid')}</Frame><Frame name="Notes" flex="col" grow={1} gap={10}>{kids}</Frame></Frame>
const Li = (tag, s) => <Frame name={s} flex="row" w="fill" gap={12} items="start"><Frame name="Tag" flex="row" h={22} px={8} items="center" rounded={6} bg={tag=='New'?op.MarkSoft:op.Side}>{L(tag,12,'Ink',600)}</Frame>{L(s,15,'Ink',400,22,{w:'fill'})}</Frame>
const Log = <Frame name="Changelog page (notepin.app/changelog)" flex="col" w={1440} rounded={16} overflow="hidden" bg={op.Paper} stroke={op.Line} shadow="0 20 50 #00000018">
 {TopNav('log')}
 {Wrap('Changelog',[H2('Changelog','What changed in each version. The app shows the same notes when it updates.'),
  <Frame name="Entries" flex="col" w={1000}>{Entry('1.1','2 February 2027',[Li('New','Ask follow-up questions about a recording.'),Li('Fixed','Sync no longer stops when the Mac wakes from sleep.')])}{Hr()}{Entry('1.0','12 January 2027',[Li('New','First release: Bluetooth sync, on-device transcripts, notes from Claude.')])}</Frame>,
  <Frame name="Feed" flex="row" gap={8} items="center">{I('dot.radiowaves.up.forward',13,'Mid')}{L('RSS feed · Full history on GitHub Releases',14,'Mid',500)}</Frame>])}
 {Footer}
</Frame>

const NoteRow = (k, v) => <Frame name={k} flex="col" w="fill" gap={4}>{L(k,13,'#63635D',600)}<Text w="fill" size={14} color="#1A1A18" font="SF Pro" lineHeight={21}>{v}</Text></Frame>
const Notes7 = <Frame name="Search and AI answers" flex="col" w={560} p={32} gap={20} rounded={16} bg="#FFFFFF" stroke="#D9D9D4">
 <Text size={22} weight={700} color="#1A1A18" font="SF Pro">For search and AI answers</Text>
 <Text w="fill" size={14} color="#55554F" font="SF Pro" lineHeight={21}>Not seen on the page. This is what makes Google, ChatGPT, Perplexity and Claude find it and quote it correctly.</Text>
 {NoteRow('Page title','NotePin: Mac app for Plaud NotePin, offline transcription')}
 {NoteRow('Description','Copy Plaud NotePin recordings to your Mac over Bluetooth and transcribe them on-device. No minute limits or subscription. Open source, $9.99 once.')}
 {NoteRow('Words people search','Plaud NotePin Mac app · transcribe Plaud recordings offline · Plaud without subscription · Plaud minutes limit')}
 {NoteRow('Structured data','SoftwareApplication (macOS, price 9.99 USD, GPL-3.0, link to source), FAQPage from the questions, Organization.')}
 {NoteRow('Answers AI can quote','The FAQ is plain text on the page, one short answer under each question. Facts (price, devices, macOS version, what is sent) are said once, the same way everywhere.')}
 {NoteRow('llms.txt','A short plain-text summary of the app, price, requirements and links, at /llms.txt.')}
 {NoteRow('Fast and simple','A static page with no tracking scripts. Text is real text, not images. Sitemap, canonical links and a 1200×630 share image.')}
 {NoteRow('Changelog','Its own page, one heading per version. Fresh dated content helps search, and the same notes feed the in-app update window and GitHub Releases, so they are written once.')}
</Frame>

return <Frame name="Landing page" flex="col" p={80} gap={60} bg="#E9E9E6">
{PageTitle('7  Landing page','One page and a changelog, in the same look as the app. It says plainly that the code is open source and the $9.99 app is the ready-made version.')}
<Frame name="Pages" flex="row" gap={60} items="start">{Home}<Frame name="Right" flex="col" gap={60}>{Log}{Notes7}</Frame></Frame>
</Frame>
