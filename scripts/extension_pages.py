"""The website directory, examples, setup pages and sitemap share a single list."""
from html import escape
import hashlib

SITE = "https://ethansk.github.io/hey-mac/"
INSTALL = ("Set up Hey Mac", "./#setup")
LIGHTS_ACTION_SITE = "https://ethansk.github.io/lights-action/"
FEATURES = {
    "lights-action": (
        "Lights Action", "See your voice in the room.",
        "A thought comes to you. You start talking and a lamp brightens with your voice. You can see the mic picking you up without looking away.",
        "One light in each selected room follows the sound level. In a blue room, it might glow amber. In a room with several colours, it chooses a lamp that already stands out.",
        ["Switch on a compatible colour light. Connect your Philips Hue Bridge to the same network as your Mac. Say “Open Lights Action” to show the companion app and connect Hue there. “Open Mic Light” and “Open Light Cue” still work.",
         "For Hey Mac’s built-in effect instead, install Node.js 22 or later. On Home, open Commands → Lights Action and click the gear beside Microphone lights. Enter the bridge’s address, press its link button and click Connect. Hey Mac saves the key in Keychain.",
         "Under Lights Action, choose a room or all eligible rooms. Turn on Microphone lights. With Hey Mac listening, try “Set Lights Action” followed by a room name. “Stop Lights Action” stops the built-in effect. With the separate app, it pauses all lighting. “Start Lights Action” resumes the same sources. Try “Start Lights Action mic”, “Stop Lights Action Codex voice” or “Start Lights Action music” to change just one source. Use Codex lights for spoken replies. You can also say “AI voice”."],
        "The controller on your Mac uses sound levels. The bridge gets light settings. Turn on Command flash under Lights Action to see a flash when Hey Mac sends or confirms a command. This needs a compatible Lights Action app. It uses the colour beside the command in Hey Mac. Check Last command for the result. Lights Action can stay on after a call. Manual changes take priority. Hallways, protected rooms and unsupported bulbs stay out of the effect.",
        ("Get Node.js", "https://nodejs.org/en/download"), []),
    "agent-flow": (
        "Agent Flow", "Dictate without reaching for the record button.",
        "Start and stop dictation, or send it to a Codex chat.",
        "Start and Stop control the same Agent Flow recording. Starting twice leaves a recording alone. Stopping when idle won’t start one.",
        ["Install and open Agent Flow on this Mac. Enable dictation in the app.",
         "In Hey Mac, open Commands on Home. Under Agent Flow, choose which commands to use. Start and Stop control dictation. Send Agent Flow records a message for Codex.",
         "Say “Start Agent Flow”, dictate your text, then say “Stop Agent Flow”. Just saying the name leaves recording alone."],
        "Stopping by voice needs an Agent Flow version that supports Stop. A sent request alone can’t confirm that dictation finished.",
        ("Get Agent Flow","https://github.com/EthanSK/AgentFlow/releases/latest"),
        [("Start Agent Flow","Recording","Agent Flow is listening for dictation."),("Stop Agent Flow","Stopped","The same dictation session has ended.")]),
    "agent-flow-bridge": (
        "Agent Flow Bridge", "Go straight back to the good bit.",
        "Pause or rewind video with the Mac app and Chrome extension.",
        "Agent Flow Bridge connects Hey Mac to supported Chrome players. You can also set the current tab’s zoom. The video controls work independently of Agent Flow dictation. While Hey Mac is listening, it can pause the video when you speak and resume when you stop.",
        ["Follow the Bridge installer instructions for the Mac app and its Chrome extension.",
         "Open the extension in the Chrome profile you use for video. Check the Bridge connection, then enable its commands in Hey Mac under Home → Commands → Agent Flow Bridge.",
         "Play a supported video. Try “Pause video” or “Rewind video twenty”. To enlarge the page, try “Set zoom 150”."],
        "Player controls vary by site. Under More Settings, choose Pause video while speaking or Pause video while Codex speaks. Set how long to wait before resuming. View audio graph shows what the mic hears before and after filtering Mac sound. Other nearby voices can also count. YouTube volume changes the player’s own level. Chrome may share a zoom setting across pages on the same site.",
        ("Install Agent Flow Bridge","https://github.com/EthanSK/AgentFlow/tree/main/companions/youtube-bridge#install"),
        [("Pause video","01:42","The Chrome player pauses here."),("Rewind video twenty","01:22","The playhead moves back 20 seconds."),("Set zoom 150","150%","The current site is enlarged.")]),
    "codex-voice": (
        "Codex Voice", "A conversation, one phrase away.",
        "Start a Codex Voice call, mute your mic or silence spoken replies.",
        "Choose the exact phrase that opens your call. During a conversation, control the microphone and spoken replies separately or address both together.",
        ["Install Codex for Mac and make sure Voice works there. Set up Hey Mac’s microphone and shortcut permissions.",
         "Enable Codex Voice in Commands on Home. Check the Start and End phrases and the shortcuts shown in Hey Mac.",
         "Say “Hello Chat” to open Voice. Use “Show Voice” to return to your conversation."],
        "Hey Mac runs the configured shortcuts. Sent means the shortcut went out. Check the call controls for the resulting mute state.",
        INSTALL, [("Show Voice","Call in view","Return to the Voice conversation."),("Mute mic","Microphone","Send the microphone shortcut only."),("Mute Chat","Both sides","Send the microphone and sound shortcuts once each.")]),
    "codex-model-bar": (
        "Codex Model Bar", "Set the pace of a conversation.",
        "Change your Codex Voice chat’s speed or set preferences for new calls.",
        "The Set speed command uses Codex Model Bar to change the current Voice chat’s speed. It keeps the model and reasoning effort you chose.",
        ["Install and open Codex Model Bar build 62 or later. Follow its permission prompts.",
         "Enable Codex Model Bar under Commands on Home. Use the gear beside Set speed to check your phrases.",
         "During a Voice call, say “Set speed Fast”. Choose a speed supported by the current model."],
        "Available speeds depend on the model. Codex may remember a choice for later chats. Startup preferences for new calls live separately in Hey Mac Settings.",
        ("Get Codex Model Bar","https://ethansk.github.io/codex-model-bar/"),
        [("Set speed Standard","Standard","Keep your model and reasoning effort."),("Set speed Fast","Fast","Request a faster response on this chat."),("Set speed Ultrafast","Ultrafast","Only available on supported models.")]),
    "spotify": (
        "Spotify", "Keep the music under your voice.",
        "Turn down the Spotify desktop app without changing the volume on your Mac.",
        "Give Spotify an exact level or adjust it a little. Automatic lowering during Voice has its own limit, so an ordinary volume command won’t rewrite it.",
        ["Open the Spotify desktop app on this Mac. Start the music you want to adjust.",
         "Turn on Spotify under Commands on Home. Allow Hey Mac to control Spotify if macOS asks.",
         "Try “Spotify volume forty”. For automatic lowering, choose your maximum Spotify volume during Voice in Settings."],
        "These commands adjust Spotify itself. Playback commands can also affect other players through the Mac’s media key.",
        INSTALL, [("Spotify volume forty","40%","Only the Spotify player changes."),("Spotify volume plus ten","50%","Add ten percentage points."),("Spotify volume minus ten","40%","Return to the first level.")]),
    "speaker-destinations": (
        "Speaker destinations", "Take your sound with you.",
        "Give an output a short name and switch to it as you leave your desk.",
        "The same spoken name can refer to a playback device or a supported relay. Your command microphone and alert output have their own settings.",
        ["Connect a playback device. In Hey Mac, open Speaker destinations under Commands on Home.",
         "Use Switch audio’s settings to choose the output and give it a name you’ll remember, like Kitchen.",
         "Say “Switch audio Kitchen”. Once you’ve moved, say “Switch audio Previous” to go back to the last available route."],
        "The example uses made-up room names. Your speakers must be available. A relay also needs its own working local setup.",
        INSTALL, [("Switch audio Kitchen","Kitchen","Music moves to a saved output."),("Switch audio Previous","Desk","Return to the previous destination.")]),
    "notification-replies": (
        "Notification replies", "Answer the chat you heard.",
        "Answer a compatible Codex notification out loud or open the original chat.",
        "When a compatible notification arrives, Hey Mac keeps the reply tied to the conversation that sent it. A floating panel shows what you’re replying to.",
        ["Connect a compatible Codex notification speaker and reply client. Ordinary macOS notifications don’t provide a reply session.",
         "Open Commands on Home and enable Notification replies. Check listening and the notification settings.",
         "When the panel offers Reply, say “Reply”, dictate, then say “Send reply” or “End reply” to submit. Use “Cancel reply” to discard a draft."],
        "During a Voice call, spoken reply capture is unavailable. With supported notifications, Shut up stops that announcement and closes the panel without sending anything.",
        ("Read the client requirements","https://github.com/EthanSK/hey-mac/blob/main/docs/notification-replies.md"),
        [("Reply","Listening","The draft belongs to the original chat."),("Cancel reply","Discarded","No reply is sent."),("Open chat","Original chat","Open the conversation that notified you.")]),
    "philips-hue": (
        "Philips Hue", "A little brighter. A little warmer.",
        "Brighten the lights or switch to warm white. Lights that are off stay off.",
        "Say “Light brightness plus ten” and a lamp at 40% goes to 50%. A lamp at 60% goes to 70%. Say “Set light brightness to forty” to bring both to 40%.",
        ["Connect your Hue Bridge to the same network as your Mac. Install Node.js 22 or later.",
         "On Home, open Commands → Lights Action. Click the gear beside Microphone lights and open Connect a Hue Bridge. Enter the address, press the button on the bridge and click Connect.",
         "Pause any lighting effects. Check Philips Hue under Commands, turn on the lamps you want to adjust and say “Light colour blue”."],
        "Brightness ranges from 1% to 100%. On colour lights, “Light colour plus ten” moves a tenth of the way around the colour wheel. “Light colour minus ten” goes the other way. Say “Light brightness undo” or “Light colour undo” to go back one step.",
        INSTALL, [("Light brightness plus ten","50%","A lamp at 40% gets a little brighter."),
                  ("Light brightness minus ten","30%","A lamp at 40% gets a little dimmer."),
                  ("Light colour blue","Blue","The lamp changes colour and keeps its brightness.")]),
    "music-lights": (
        "Music lights", "Give music its own lighting.",
        "Let a song fill the room while a few lamps pick up your voice.",
        "The separate Lights Action app follows music on your Mac. With a compatible version you can choose the player and give speech and music their own lamps. Hey Mac shows which app is playing and how many lamps each effect uses.",
        ["You’ll need the separate Lights Action app running on your Mac. It’s an optional companion, distributed separately from Hey Mac.",
         "Connect Hue in Lights Action. Choose the music apps there. If Hey Mac already has a built-in mic effect running, turn it off first.",
         "In Home → Commands, turn on Music lights. Turn on Microphone lights too for separate lamps that follow your voice. The switches work in either order."],
        "A switch can be on while there is no music to follow. Reply lighting requires a confirmed call and isolated Codex output. Your music stays in the player.",
        ("Meet Hey Mac’s mic effect","./lights-action.html"),
        [("Music lights","Music","A selected player is sending music to the lights."),("Voice replies","Replies","An optional colour for isolated Codex speech."),("No signal","Idle","A silent player gives the effect nothing to follow.")])
}

def room():
    return """<div class="room-player" data-room>
      <div class="room-stage" data-stage>
        <canvas aria-label="Three-dimensional reading room with a lamp that rises with the example voice" role="img"></canvas>
        <div class="fallback-art" aria-hidden="true"><i></i><b></b></div>
        <div class="scene-tabs" aria-label="Lighting example" role="group">
          <button type="button" data-scene="blue" aria-pressed="true">Blue room</button>
          <button type="button" data-scene="accent" aria-pressed="false">Mixed colours</button>
        </div>
      </div>
      <div class="demo-controls">
        <div class="demo-caption" aria-label="Imagine a light that comes on when you have an idea.">Imagine a light that comes on when you have an idea.</div>
        <div class="demo-track">
          <button type="button" data-transport aria-label="Pause example" title="Pause example">Ⅱ</button>
          <div class="wave-track"><div class="wave-bars" aria-hidden="true"></div>
            <input type="range" min="0" max="7400" step="10" value="0" aria-label="Example speech position">
          </div>
          <time>0:00</time>
        </div>
        <span class="example-note">Silent demo · Simulated speech · No mic or lights needed</span>
      </div>
    </div>"""

def asset(docs,name):
    return f'./{name}?v={hashlib.sha256((docs/name).read_bytes()).hexdigest()[:12]}'

def icon(key):
    paths={
        'agent-flow':'M3 10v4m4-8v12m5-15v18m5-14v10m4-7v4',
        'agent-flow-bridge':'M4 4h16q2 0 2 2v12q0 2-2 2H4q-2 0-2-2V6q0-2 2-2ZM10 8l6 4-6 4Z',
        'codex-voice':'M5 4q1-1 3 0l2 4-2 3q2 4 5 5l3-2 4 2q1 1 0 3c-2 5-10 0-14-5C3 10 2 6 5 4Z',
        'codex-model-bar':'M3 18a10 10 0 1 1 18 0H3ZM12 15l5-6M6 12h1m5-5v1',
        'spotify':'M9 18a3 2.5 0 1 1-6 0 3 2.5 0 1 1 6 0V6l11-2v12a3 2.5 0 1 1-6 0 3 2.5 0 1 1 6 0M9 10l11-2',
        'speaker-destinations':'M5 20V4q0-2 2-2h10q2 0 2 2v16q0 2-2 2H7q-2 0-2-2Zm11-5a4 4 0 1 1-8 0 4 4 0 1 1 8 0M12 6v1',
        'notification-replies':'M5 4h14q2 0 2 2v10q0 2-2 2H9l-5 4v-4q-1 0-1-2V6q0-2 2-2ZM7 9h10M7 13h6',
        'philips-hue':'M17 12a5 5 0 1 1-10 0 5 5 0 0 1 10 0M12 2v2m0 16v2M2 12h2m16 0h2M5 5l1.5 1.5m11 11L19 19M5 19l1.5-1.5m11-11L19 5',
        'music-lights':'M2 13h4l3-9 5 16 3-9 2 2h3',
        'lights-action':'M10 21h4M8 17C8 13 5 13 5 9a7 7 0 1 1 14 0c0 4-3 4-3 8ZM12 17v-6'
    }
    return f'<svg class="ex-symbol" width="28" height="28" viewBox="0 0 24 24" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round" fill="none" aria-hidden="true"><path d="{paths[key]}"/></svg>'

def home(docs):
    links=[]
    for slug,(name,title,desc,*_) in FEATURES.items():
        if slug=='lights-action':continue
        links.append(f'<a href="./{slug}.html">{icon(slug)}<h3>{name}</h3><p>{escape(desc)}</p><span>Explore {name} →</span></a>')
    name,title,desc,*_=FEATURES['lights-action']
    return f"""<section id="extensions" class="extensions" aria-labelledby="extensions-title">
    <div class="ex-top"><h2 id="extensions-title">Integrations</h2>
    <p>Try the examples below, then open Commands on Home to choose which apps to control.</p></div>
    <div class="light-feature">
      <div class="feature-copy"><p class="eyebrow">{icon('lights-action')} {name} · Philips Hue</p>
      <h3>{title}</h3><p>{desc}</p><a class="button" href="./lights-action.html">Meet Lights Action →</a></div>
      {room()}
    </div>
    <div class="feature-list">{''.join(links)}</div>
    </section>"""

def preview(slug,examples):
    phrase,label,detail=examples[0]
    choices=''.join(f'<button type="button" data-result="{escape(result)}" data-description="{escape(description)}" aria-pressed="{str(i==0).lower()}">{escape(phrase)}</button>' for i,(phrase,result,description) in enumerate(examples))
    return f"""<div class="example-player" data-example>
        <div class="example-screen" aria-live="polite">
        <div class="screen-glyph">{icon(slug)}</div>
        <strong>{escape(label)}</strong><p>{escape(detail)}</p>
        </div>
        <div class="sample-commands" role="group" aria-label="Try a simulated example">{choices}</div>
        <p class="example-note">Choose an example. Nothing changes on your Mac.</p></div>"""

def page(docs,slug,feature,next_slug):
    name,title,desc,about,steps,limit,(link,url),examples=feature
    interactive=room() if slug=='lights-action' else preview(slug,examples)
    companion = (f'<p><a href="{LIGHTS_ACTION_SITE}">Get Lights Action for Mac ↗</a></p>'
                 if slug in ("lights-action", "music-lights") else "")
    script="mic-light.js" if slug=='lights-action' else "examples.js"
    tag="Philips Hue" if slug=="lights-action" else "Optional app" if slug=="music-lights" else "Hey Mac"
    return f"""<!doctype html>
<!-- Generated by scripts/extension_pages.py. -->
<html lang="en"><head>
<meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>{name} · Hey Mac for Mac</title><meta name="description" content="{escape(desc)}">
<link rel="canonical" href="{SITE}{slug}.html">
<meta property="og:type" content="website"><meta property="og:title" content="{name} · Hey Mac">
<meta property="og:description" content="{escape(desc)}"><meta property="og:url" content="{SITE}{slug}.html">
<meta property="og:image" content="{SITE}{asset(docs,'og.png')[2:]}">
<meta property="og:image:width" content="1200"><meta property="og:image:height" content="630">
<meta property="og:image:alt" content="Hey Mac for Mac with blue sound waves">
<meta name="twitter:card" content="summary_large_image"><meta name="twitter:title" content="{name} · Hey Mac">
<meta name="twitter:description" content="{escape(desc)}"><meta name="twitter:image" content="{SITE}{asset(docs,'og.png')[2:]}">
<link rel="icon" href="{asset(docs,'icon.svg')}">
<link rel="stylesheet" href="{asset(docs,'styles.css')}">
<link rel="stylesheet" href="{asset(docs,'extensions.css')}">
<script type="module" src="{asset(docs,script)}"></script></head>
<body class="extension-page ex-{slug}"><a class="skip-link" href="#main">Skip to content</a>
<header class="topbar"><a class="brand" href="./">Hey Mac</a>
<nav aria-label="Navigation"><a href="./#extensions">Integrations</a><a href="#setup">Setup ↓</a></nav></header>
<main id="main"><section class="feature-hero">
<div class="feature-copy"><p class="eyebrow">{icon(slug)} {name} · {tag}</p>
<h1>{escape(title)}</h1><p>{escape(desc)}</p>
<a class="button" href="#setup">Set up {name} ↓</a></div>
{interactive}</section>
<section class="ex-story"><p class="eyebrow">How it works</p><h2>{escape(about)}</h2></section>
<section id="setup" class="ex-setup"><div><h2>Set up {name}</h2>
<p>Start with the <a href="./#setup">Mac setup guide</a>. In Hey Mac, open Home → Commands to find the settings for {name}.</p>
<a href="{url}" class="button">{link} ↗</a>{companion}</div>
<div><ol>{''.join(f'<li>{escape(step)}</li>' for step in steps)}</ol>
<p class="ex-limit">{escape(limit)}</p></div></section>
</main><footer class="next-extension"><a href="./#extensions">← All integrations</a>
<a href="./{next_slug}.html">{FEATURES[next_slug][0]} →</a></footer></body></html>
"""

def prepare(docs,check):
    slugs=list(FEATURES)
    files={slug+'.html':page(docs,slug,FEATURES[slug],slugs[(i+1)%len(slugs)]) for i,slug in enumerate(slugs)}
    files['sitemap.xml']='<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">\n'+''.join(f'  <url><loc>{SITE}{item}</loc></url>\n' for item in ['',*files])+'</urlset>\n'
    for name,contents in files.items():
        if check:
            if (docs/name).read_text()!=contents:raise ValueError('Regenerate '+name)
        else:(docs/name).write_text(contents)
    return home(docs)
