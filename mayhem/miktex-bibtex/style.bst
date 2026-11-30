ENTRY{title author year}{}{}
FUNCTION{article}{ cite$ ":" * title "t" change.case$ * ":" * year * write$ newline$ }
FUNCTION{book}{ cite$ ":" * author #1 "{vv~}{ll}" format.name$ * write$ newline$ }
FUNCTION{default.type}{article}
READ
ITERATE{call.type$}
