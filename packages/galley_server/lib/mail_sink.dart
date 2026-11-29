/// A mail relay on this machine that keeps what it is sent: [MailSink]. Where a Galley server
/// that is not hosted mails its sign-in codes: the one `galley host` runs, and the ones the
/// server's tests run.
///
/// Its own library, as [testing] is: it needs dart:io, and galley_server's main library is
/// also the canvas's, in a browser.
library;

export 'src/mail_sink.dart';
