# voz-replace

Say a short phrase and Voz types longer text: your email, a link or a signature.

- Say "my email" and Voz types your address. A dictation that is only the shortcut gives just the text, without a period
- "my signature" becomes "Best,\nLeonard" across two lines
- "my mail, my email" lets several phrasings give the same text

```
voz install voz-replace
```

Add a replacement with Add replacement on Replace's page under Extensions, or in the terminal:

```
voz replace add "my email, my mail" you@example.com
voz replace add "my signature" "Best,\nLeonard"
voz replace test "send it to my email"
voz replace list
voz replace remove "my email, my mail"
```

Phrases match whole words, ignore case, and don't care how many spaces sit between words. Write `\n` for a new line.

Replace runs after cleanup, on the text Voz types, so the model can't change a replacement back. Your rules are in `~/.voz/data/voz-replace/rules.json`. To fix a name Voz mishears, add it to the Dictionary instead: `voz vocabulary add "air pods -> AirPods"`. The Dictionary also helps the speech model hear it.
