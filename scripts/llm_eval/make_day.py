# Synthetic "day" transcript with planted facts, for testing summarisers. Not real speech.
import random, json
random.seed(7)
scenes = [
("08:42", "Okay so quick standup. Priya says the Android build is still crashing on Samsung devices, she thinks it's the camera permission flow. I said I'd look at it after lunch. Rahul mentioned the staging database migration is scheduled for Thursday night at eleven. Nobody objected. Also we agreed to move the design review from Wednesday to Friday at three because Meera is out."),
("09:30", "Hi, yes, this is about the dentist appointment. Can we do the twenty-fourth? Tuesday the twenty-fourth at ten fifteen works. Great, Doctor Kulkarni, okay. And I need to bring the insurance card, got it. Thank you."),
("10:05", "So for the Acme proposal, the budget they gave us is forty-two thousand dollars, fixed price, and they want the first milestone delivered by December twelfth. Arjun will draft the scope document by Monday. I told them we would not include the admin dashboard in phase one. They were fine with that."),
("12:20", "Mom called. Dad's blood pressure appointment got moved to the second of December. She wants me to book train tickets to Pune for the twenty-ninth, the evening train. I said I'd do it tonight. Also remember to send her the photos from Diwali."),
("14:10", "Okay, debugging the Samsung crash. It's not the camera permission, it's the photo picker returning a null URI on Android fourteen. The fix is to fall back to the legacy picker. I'll push the fix to a branch called fix slash photo picker and ask Priya to test on her S23."),
("16:45", "Call with Vikram from the investor side. He wants the monthly metrics by the fifth of every month instead of the tenth. Current monthly recurring revenue is eighteen thousand four hundred. He also introduced us to Neha at Sequoia Scout, she'll email next week. I promised to send him the updated deck by Friday."),
("19:30", "Note to self. Cancel the gym membership before the thirtieth or they charge another year. Buy a birthday gift for Ananya, her birthday is on the third. She mentioned she wants the Kindle Paperwhite."),
]
facts = [
 ("Android crash cause", ["photo picker", "null"]),
 ("Staging DB migration time", ["thursday"]),
 ("Design review moved to", ["friday"]),
 ("Dentist appointment", ["24", "10:15|ten fifteen"]),
 ("Acme budget", ["42,000|42000|forty-two thousand|\\$42"]),
 ("Acme milestone date", ["december 12|12 december|dec 12|december twelfth"]),
 ("Scope doc owner", ["arjun"]),
 ("Train to Pune date", ["29"]),
 ("MRR", ["18,400|18400|eighteen thousand four hundred|18.4"]),
 ("Metrics due day", ["5th|fifth"]),
 ("Deck due", ["friday"]),
 ("Gym cancel deadline", ["30"]),
 ("Ananya gift", ["kindle"]),
 ("Ananya birthday", ["3rd|third|3 "]),
]
filler = ["yeah", "okay", "right", "so anyway", "hmm", "let me check", "can you hear me", "one second",
 "the traffic was bad today", "did you see the match last night", "I'll grab a coffee", "the weather is nice",
 "where did I keep my keys", "sorry, go on", "that's interesting", "I'm not sure about that", "let's see",
 "what time is it", "the wifi is slow again", "I need to charge my phone", "lunch was good", "uh huh",
 "we should do that sometime", "that reminds me of something", "true, true", "I'll think about it",
 "is this thing recording", "anyway, where was I", "okay cool", "no worries", "makes sense"]
def chatter(n):
    out=[]
    while sum(len(s.split()) for s in out) < n:
        out.append(random.choice(filler).capitalize() + random.choice([".", "?", ".", "..."]))
    return " ".join(out)
parts=[]
for t, s in scenes:
    parts.append(f"[{t}] " + chatter(650) + " " + s + " " + chatter(650))
text="\n\n".join(parts)
open("day.txt","w").write(text)
json.dump(facts, open("facts.json","w"))
print(len(text.split()), "words")
