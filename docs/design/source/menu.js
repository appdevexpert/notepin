const MB = (icon, c) => <Frame name="Menu bar" flex="row" w={340} h={28} px={14} gap={14} items="center" justify="end" rounded={7} bg={op.Paper}>{I(icon,16,c||'Ink')}{I('wifi',15)}{T('Mon 14 Dec  9:41',13)}</Frame>
const RR = (t, m, st) => <Frame name={t} flex="row" w="fill" gap={10} px={8} py={7} items="center" rounded={8}><Frame name="Text" grow={1} flex="col" gap={2}><Text w="fill" size={13} weight={500} color={op.Ink} font="SF Pro" truncate>{t}</Text>{T(m,12,'Mid')}</Frame>{I('chevron.right',10,'Wave')}</Frame>
const Recent = () => <Frame name="Recent" flex="col" w="fill" px={8} py={8} gap={1}><Frame name="Label" px={8} pb={3} flex="row">{T('Recent',11,'Mid',600)}</Frame>{RR('Pricing call with Dana','Today 11:20 · 42 min')}{RR('Idea: weekly digest email','Today 9:05 · 3 min')}{RR('Garage estimate','Yesterday 16:48 · 12 min')}</Frame>
const Foot = (lock) => <Frame name="Footer" flex="row" w="fill" px={16} py={12} gap={4} items="center">{lock?null:Btn('Open Library')}<Frame name="Space" grow={1} h={1} />{lock?null:IG('gearshape')}{IG('power')}</Frame>
const Ru = () => <Rectangle w="fill" h={1} bg={op.Line} />
const Pnl = (icon, c, title, sub, extra, o={}) => <Frame name="Panel" flex="col" w={340} rounded={14} bg={op.Paper} stroke={op.Line} shadow="0 16 40 #00000026"><Frame name="Status" flex="col" w="fill" p={16} gap={12} bg={op.Side} roundedTL={14} roundedTR={14}><Frame name="Line" flex="row" w="fill" gap={10} items="center"><Frame name="Pin" w={18} h={36} rounded={9} bg={op.Ink}><Ellipse x={6.5} y={7} w={5} h={5} bg={o.led||'#FFE14D'} /></Frame><Frame name="Text" grow={1} flex="col" gap={2}>{T(title,14,'Ink',600)}{P(sub,12,'Mid',400,17)}</Frame>{o.bat===false?null:T('75%',12,'Mid')}{o.sync?IB('arrow.clockwise'):null}</Frame>{extra||null}</Frame>{Ru()}{o.lock?null:Recent()}{o.lock?null:Ru()}{Foot(o.lock)}</Frame>
const M = (n, t, ic, c, pn, note) => Cd(340, n, t, <Frame name="Screen" flex="col" gap={8}>{MB(ic,c)}{pn}</Frame>, note)
const IB = (n, on) => <Frame name={'Button '+n} w={28} h={28} flex="row" items="center" justify="center" rounded={8} bg={on?op.Hover:op.Field} stroke={op.FieldLine}>{I(n,13,'Ink')}</Frame>
const IG = (n) => <Frame name={'Icon '+n} w={28} h={28} flex="row" items="center" justify="center">{I(n,15,'Mid')}</Frame>
const Prog = (pct, ...b) => <Frame name="Progress row" flex="row" w="fill" gap={8} items="center"><Frame name="Track" grow={1} h={5} rounded={3} bg={op.Line}><Rectangle w={Math.round((308-b.length*36)*pct)} h={5} rounded={3} bg={op.Ink} /></Frame>{b}</Frame>
const Bt = (...b) => <Frame name="Buttons" flex="row" gap={8}>{b}</Frame>
const Toast = (title, body, btn) => <Frame name="Notification" flex="row" w={340} p={14} gap={12} items="center" rounded={16} bg={op.Paper} stroke={op.Line} shadow="0 16 40 #00000026">{Logo(38)}<Frame name="Text" grow={1} flex="col" gap={2}>{T(title,13,'Ink',600)}{P(body,12,'Mid',400,17)}</Frame></Frame>
return <Frame name="Menu bar" flex="col" p={80} gap={90} bg="#E9E9E6">
{PageTitle('3  Menu bar','How the pin is doing, and the last few recordings. Everything else lives in the main window.')}
{Sec('A sync, from start to finish',[
 M('3.1','Up to date','waveform','Ink',Pnl('','','Up to date','Synced 4 minutes ago',null,{sync:true}),'The round arrow syncs now, next to the battery. Syncs by itself every 15 minutes anyway. Clicking a recording opens it.'),Nxt(300),
 M('3.2','Connecting','arrow.triangle.2.circlepath','Ink',Pnl('','','Connecting to your pin…','Usually a few seconds',Prog(0.08,IB('stop.fill'))),'Finding, unlocking and reading the list are one step. Only Stop here, as there is nothing to pause yet.'),Nxt(300),
 M('3.3','Copying','arrow.down.circle','Ink',Pnl('','','Copying 2 of 5','Keep the pin near your Mac',Prog(0.48,IB('pause.fill'),IB('stop.fill'))),'One bar for the whole job, with Pause and Stop beside it. Pausing keeps what was copied.'),Nxt(300),
 M('3.4','Transcribing','text.bubble','Ink',Pnl('','','Transcribing 1 of 5','You can take your pin with you now',Prog(0.2,IB('pause.fill'),IB('stop.fill'))),'The pin has already disconnected, and this says so. Same two buttons in the same place.'),Nxt(300),
 M('3.5','Done','waveform','Ink',<Frame name="Notifications" flex="col" gap={12}>{Toast('5 new recordings','Pricing call with Dana, Idea: weekly digest email, and 3 more')}{Toast('Pricing call with Dana','Agreed to drop the free plan and launch one paid version in March.')}</Frame>,'One notification per sync: a list for several recordings, or the summary line for a single one. Clicking opens it.')
])}
{Sec('When the pin can’t sync',[
 M('3.6','Pin is recording','record.circle','Bad',Pnl('','','Your pin is recording','Syncs by itself when you stop',null,{led:'#FF5F57'}),'The pin can’t send its list while recording. No button, because there’s nothing to do.'),Gp(),
 M('3.7','Pin not found','waveform','Ink',Pnl('','','Can’t find your pin','Force-quit the Plaud app on your phone, then press the pin to wake it.',Bt(Btn('Try Again',true)),{bat:false}),'Only after a sync you started. A missed automatic sync stays quiet and shows 3.1.'),Gp(),
 M('3.8','Copying stopped','waveform','Ink',Pnl('','','Copied 2 of 5','The pin moved too far away. The rest copy next time.',null,{sync:true}),'What was copied is kept.'),Gp(),
 M('3.9','Bluetooth off','exclamationmark.triangle','Warn',Pnl('','','Bluetooth is off','Turn it on to sync. Your library still works.',Bt(Btn('Open Bluetooth Settings')),{bat:false}),'Clears by itself when Bluetooth is back.'),Gp(),
 M('3.10','Plaud key stopped working','exclamationmark.triangle','Warn',Pnl('','','Your pin didn’t unlock','Sign in to Plaud again to get a new key.',Bt(Btn('Sign In…',true)),{bat:false}),'After resetting the pin or moving it to another Plaud account. Opens step 1.4.')
])}
{Sec('Other moments',[
 M('3.11','No license yet','lock','Mid',Pnl('','','Enter your license to start','Your key is in your purchase email.',Bt(Btn('Enter License…',true)),{lock:true,bat:false}),'Everything else is hidden until a key is activated.'),Gp(),
 M('3.12','Setup not finished','waveform','Mid',Pnl('','','Finish connecting your pin','Takes about a minute.',Bt(Btn('Finish Setup',true)),{bat:false,lock:true}),'After Skip for Now in setup.'),Gp(),
 M('3.13','Update ready','waveform','Ink',Pnl('','','Up to date','Synced 4 minutes ago',[<Frame name="Update" flex="row" w="fill" gap={10} p={10} items="center" rounded={9} bg={op.MarkSoft}><Frame name="Text" grow={1} flex="col">{T('NotePin 1.1 is ready',13,'Ink',500)}</Frame>{LinkT('Restart')}</Frame>],{sync:true}),'Waits until you’re ready. Never interrupts a sync.')
])}
</Frame>
