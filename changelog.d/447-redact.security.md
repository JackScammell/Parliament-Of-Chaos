- **More forms of a Windows home folder are removed from text (#447).** The shared rule that hides the user name in a
  home-folder path now also covers `C:\\Users\\<name>` (two backslashes) and any letter case (`c:\users\<name>`,
  `c:/users/<name>`). In `C:/Users/<name>` the drive letter is now removed too. Commands that use this rule include
  `/chaos:quest`, `/chaos:legend-lore` and `/chaos:reckoning`.
