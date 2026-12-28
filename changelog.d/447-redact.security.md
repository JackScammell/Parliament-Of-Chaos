- **More forms of a Windows home folder are removed from text (#447).** The shared rule that hides the user name in a
  home-folder path now also covers `C:\\Users\\<name>` (two backslashes), `c:\users\<name>` (any letter case) and
  `C:/Users/<name>`. `/chaos:quest`, `/chaos:legend-lore`, `/chaos:reckoning` and the ward pass use this rule.
