import Foundation
import Mailroom

enum MailHTML {
    // The only document WebKit navigates to. No sender markup is interpolated here.
    static let page = """
        <!doctype html><html><head>
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data:; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
        <meta name="viewport" content="width=device-width,initial-scale=1">
        <style>
        html{color-scheme:light dark}
        body{margin:0;background:light-dark(white,#1c1c1e);color:light-dark(#202124,#f2f2f7);font:-apple-system-body;overflow-wrap:anywhere}
        #mail{display:flow-root;padding:12px} *{box-sizing:border-box;max-width:100%!important}
        img{height:auto!important}table{border-spacing:0}td,th{min-width:0}pre{white-space:pre-wrap}
        blockquote{margin-inline:8px;padding-left:12px;border-left:2px solid light-dark(#bbb,#666)}
        a{color:light-dark(#165bc2,#80bfff)}p:first-child{margin-top:0}p:last-child{margin-bottom:0}
        @media(max-width:580px){
          td:has(>img:only-child):has(+td),td:has(>img:only-child)+td{display:block;width:100%!important;padding-inline:0!important}
          td:has(>img:only-child):has(+td){padding-bottom:12px!important}
        }
        </style></head><body><div id="mail"></div></body></html>
        """

    static func script() throws -> String {
        try ["Trackers", "MailColors", "MailDocument"].map { name in
            guard let file = Bundle.module.url(forResource: name, withExtension: "js")
            else { throw MailroomError.invalidResponse }
            return try String(contentsOf: file, encoding: .utf8)
        }.joined(separator: "\n")
    }
}
