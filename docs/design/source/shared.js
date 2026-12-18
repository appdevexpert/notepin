const X = (s, size, c, w) => <Text size={size} color={c} weight={w||400} font="SF Pro">{s}</Text>
const XI = (n, s, c) => <Icon name={'sf-symbols:'+n} size={s} color={c} />
const LinkT = (s) => <Text size={13} color={op.Ink} weight={500} font="SF Pro" textDecoration="underline">{s}</Text>
const Logo = (z) => <Frame name="App icon" w={z} h={z} rounded={z*0.24} bg="#FFE14D"><Frame name="Pin" x={z*0.32} y={z*0.16} w={z*0.36} h={z*0.68} rounded={z*0.18} bg="#1A1A18"><Rectangle x={z*0.1} y={z*0.2} w={z*0.16} h={z*0.05} rounded={z*0.025} bg="#FFE14D" /><Rectangle x={z*0.1} y={z*0.315} w={z*0.16} h={z*0.05} rounded={z*0.025} bg="#FFE14D" /><Rectangle x={z*0.1} y={z*0.43} w={z*0.09} h={z*0.05} rounded={z*0.025} bg="#FFE14D" /></Frame></Frame>
const Dots = () => <Frame name="Window controls" flex="row" gap={8}><Ellipse w={12} h={12} bg="#FF5F57" /><Ellipse w={12} h={12} bg="#FEBC2E" /><Ellipse w={12} h={12} bg="#28C840" /></Frame>
const Onn = () => <Frame name="On" w={38} h={22} rounded={11} bg={op.Btn}><Ellipse x={18} y={2} w={18} h={18} bg={op.BtnText} /></Frame>
const Off = () => <Frame name="Off" w={38} h={22} rounded={11} bg={op.Wave}><Ellipse x={2} y={2} w={18} h={18} bg="#FFFFFF" /></Frame>
const Bar = (w, pct) => <Frame name="Progress" w={w} h={5} rounded={3} bg={op.Line}><Rectangle w={w*pct} h={5} rounded={3} bg={op.Ink} /></Frame>
const PageTitle = (t, s) => <Frame name="Title" flex="col" gap={10}><Text size={44} weight={700} color="#1A1A18" font="SF Pro">{t}</Text><Text size={20} color="#55554F" font="SF Pro">{s}</Text></Frame>
const Cd = (w, n, t, win, note) => <Frame name={n+' '+t} flex="col" w={w} gap={16}><Text size={22} weight={600} color="#1A1A18" font="SF Pro">{n+'  '+t}</Text>{win}<Text w="fill" size={16} color="#55554F" font="SF Pro" lineHeight={24}>{note}</Text></Frame>
const Nxt = (h) => <Frame name="Next" w={90} h={h} flex="row" items="center" justify="center">{XI('arrow.right',30,'#8A8A83')}</Frame>
const Gp = () => <Frame name="Gap" w={90} h={10} />
const Sec = (label, k) => <Frame name={label} flex="col" gap={26}><Text size={28} weight={700} color="#1A1A18" font="SF Pro">{label}</Text><Frame name="Screens" flex="row">{k}</Frame></Frame>
const Alert = (x, y, icon, title, body, btns) => <Frame name="Alert" x={x} y={y} w={320} h="hug" flex="col" items="center" gap={12} p={22} rounded={14} bg={op.Paper} shadow="0 20 60 #00000050">{icon}<Text w="fill" size={15} weight={600} color={op.Ink} font="SF Pro" lineHeight={21} textAlign="center">{title}</Text><Text w="fill" size={13} color={op.Mid} font="SF Pro" lineHeight={19} textAlign="center">{body}</Text><Frame name="Buttons" flex="row" gap={8} pt={4}>{btns}</Frame></Frame>
