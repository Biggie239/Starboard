import Testing
@testable import BoardifyCore

struct LicenseTextTests {
    @Test("hard-wrapped lines of a paragraph flow into one line")
    func joinsWrappedLines() {
        let text = """
        Permission is hereby granted, free of charge, to any person obtaining a copy
        of this software and associated documentation files (the "Software"), to deal
        in the Software without restriction.
        """

        #expect(LicenseText.paragraphs(of: text) == [
            "Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the \"Software\"), to deal in the Software without restriction."
        ])
    }

    @Test("blank lines separate paragraphs, and indented list items lose only their indent")
    func keepsParagraphsAndListItems() {
        let text = """
        Copyright (c) 2014, John MacFarlane

        All rights reserved.


            * Redistributions of source code must retain the above copyright
              notice, this list of conditions and the following disclaimer.

        -----
        """

        #expect(LicenseText.paragraphs(of: text) == [
            "Copyright (c) 2014, John MacFarlane",
            "All rights reserved.",
            "* Redistributions of source code must retain the above copyright notice, this list of conditions and the following disclaimer.",
            "-----",
        ])
    }

    @Test("the words stay exactly the same, only the line breaks change")
    func keepsEveryWord() {
        let text = "A  B\n\tC\n\nD\r\nE  "
        let words = { (value: String) in value.split(whereSeparator: \.isWhitespace) }

        #expect(words(LicenseText.paragraphs(of: text).joined(separator: " ")) == words(text))
    }

    @Test("an empty text has no paragraphs")
    func emptyText() {
        #expect(LicenseText.paragraphs(of: "").isEmpty)
        #expect(LicenseText.paragraphs(of: "\n \n").isEmpty)
    }
}
