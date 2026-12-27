p="eazyConverter/Views/DocumentView.swift"; s=open(p).read()
a=s.index("                .accessibilityRotor(.headings)"); b=s.index("                .onChange(of: reader.currentIndex)")
open(p,"w").write(s[:a]+s[b:])
