import RayonModule
import Testing

struct SnippetTests {
    @Test(arguments: [
        ("uptime", "uptime"),
        ("uptime\n", "uptime"),
        ("#!/bin/bash\nsudo systemctl restart nginx\n", "sudo systemctl restart nginx"),
        ("#!/bin/bash\n\ncd /srv\nmake\n\n", "cd /srv\nmake"),
        ("# a note\nuptime", "# a note\nuptime"),
        ("#!/bin/bash\n", ""),
    ])
    func commandsNameNoInterpreterAndEndInNoLineBreak(code: String, commands: String) {
        #expect(RDSnippet(code: code).commands == commands)
    }
}
