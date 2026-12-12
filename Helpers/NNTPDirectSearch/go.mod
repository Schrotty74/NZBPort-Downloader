module nzbport.local/nntp-direct-search

go 1.25.0

require (
	github.com/Tensai75/nntpDirectSearch v0.2.2
	github.com/Tensai75/nntpPool v0.1.3
	github.com/Tensai75/nzbparser v0.1.0
)

require (
	github.com/Tensai75/nntp v0.1.5 // indirect
	github.com/Tensai75/subjectparser v0.1.0 // indirect
	golang.org/x/net v0.25.0 // indirect
	golang.org/x/text v0.15.0 // indirect
)

replace github.com/Tensai75/nntpPool v0.1.3 => ./nntpPool
