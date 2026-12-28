// Command mailsim serves throwaway mail accounts for the end-to-end tests:
// Proton's own mock API, plus an in-memory IMAP server and an SMTP server
// that delivers into it. It prints one JSON line with the endpoints, then
// runs until it is killed. Nothing leaves this machine.
package main

import (
	"bytes"
	"crypto/rand"
	"encoding/json"
	"io"
	"log"
	"net"
	"os"
	"strings"
	"time"

	"github.com/ProtonMail/go-proton-api/server"
	"github.com/emersion/go-imap/v2"
	"github.com/emersion/go-imap/v2/imapserver"
	"github.com/emersion/go-imap/v2/imapserver/imapmemserver"
	"github.com/emersion/go-sasl"
	"github.com/emersion/go-smtp"
)

const password = "correct horse"

// Every IMAP account; mail to any other address is dropped.
var imapUsers = []string{"one@gmail.test", "two@gmail.test"}

func main() {
	rand.Reader = textTokens{rand.Reader}
	proton := server.New(server.WithTLS(false), server.WithDomain("proton.test"))
	defer proton.Close()
	for _, name := range []string{"alice", "bob"} {
		if _, _, err := proton.CreateUser(name, []byte(password)); err != nil {
			log.Fatal(err)
		}
	}

	users := map[string]*imapmemserver.User{}
	mem := imapmemserver.New()
	for _, name := range imapUsers {
		user := imapmemserver.NewUser(name, password)
		must(user.Create("INBOX", nil))
		must(user.Create("Sent", nil))
		must(user.Create("Trash", nil))
		must(user.Create("Spam", nil))
		must(user.Create("All Mail", nil))
		mem.AddUser(user)
		users[name] = user
	}

	imapLn := listen()
	imapSrv := imapserver.New(&imapserver.Options{
		NewSession: func(*imapserver.Conn) (imapserver.Session, *imapserver.GreetingData, error) {
			return gmailSession{mem.NewSession().(mover)}, nil, nil
		},
		Caps:         imap.CapSet{imap.CapIMAP4rev1: {}, imap.CapMove: {}},
		InsecureAuth: true,
	})
	go func() { log.Fatal(imapSrv.Serve(gmailListener{imapLn})) }()

	smtpLn := listen()
	smtpSrv := smtp.NewServer(smtp.BackendFunc(func(*smtp.Conn) (smtp.Session, error) {
		return &session{users: users}, nil
	}))
	smtpSrv.Domain = "localhost"
	smtpSrv.AllowInsecureAuth = true
	go func() { log.Fatal(smtpSrv.Serve(smtpLn)) }()

	must(json.NewEncoder(os.Stdout).Encode(map[string]any{
		"proton":   proton.GetHostURL(),
		"imapPort": imapLn.Addr().(*net.TCPAddr).Port,
		"smtpPort": smtpLn.Addr().(*net.TCPAddr).Port,
		"password": password,
	}))
	select {}
}

// textTokens keeps 32-byte tokens in ASCII. The real service uses hex text
// for key passphrases; the mock draws raw bytes, which no client could type.
type textTokens struct{ io.Reader }

func (t textTokens) Read(p []byte) (int, error) {
	n, err := t.Reader.Read(p)
	if len(p) == 32 {
		for i := range p[:n] {
			p[i] = 'a' + p[i]%26
		}
	}
	return n, err
}

func listen() net.Listener {
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	must(err)
	return ln
}

func must(err error) {
	if err != nil {
		log.Fatal(err)
	}
}

// mover is a session that also moves messages between folders.
type mover interface {
	imapserver.Session
	imapserver.SessionMove
}

// gmailSession flags the special folders in every LIST answer, as Gmail does.
// The in-memory server cannot: its Create drops the special use.
type gmailSession struct{ mover }

func (gmailSession) List(w *imapserver.ListWriter, _ string, _ []string, _ *imap.ListOptions) error {
	if err := w.WriteList(&imap.ListData{Mailbox: "INBOX", Delim: '/'}); err != nil {
		return err
	}
	for name, attr := range map[string]imap.MailboxAttr{
		"Sent": imap.MailboxAttrSent, "Trash": imap.MailboxAttrTrash,
		"All Mail": imap.MailboxAttrAll, "Spam": imap.MailboxAttrJunk,
	} {
		if err := w.WriteList(&imap.ListData{
			Mailbox: name, Delim: '/', Attrs: []imap.MailboxAttr{attr},
		}); err != nil {
			return err
		}
	}
	return nil
}

// gmailListener has its connections understand the one search of Gmail's own
// that the app makes. Here "All Mail" holds nothing but archived mail, so that
// search finds all of it: every message lacks the keyword put in its place.
type gmailListener struct{ net.Listener }

func (l gmailListener) Accept() (net.Conn, error) {
	conn, err := l.Listener.Accept()
	return gmailConn{conn}, err
}

type gmailConn struct{ net.Conn }

var (
	gmailSearch = []byte(`X-GM-RAW "in:archive -in:sent"`)
	plainSearch = []byte(`UNKEYWORD $NeverUsedInAllMail0`)
)

func (c gmailConn) Read(p []byte) (int, error) {
	n, err := c.Conn.Read(p)
	copy(p[:n], bytes.ReplaceAll(p[:n], gmailSearch, plainSearch))
	return n, err
}

// session is one SMTP connection.
type session struct {
	users map[string]*imapmemserver.User
	login string
	to    []string
}

func (s *session) AuthMechanisms() []string { return []string{sasl.Plain} }

func (s *session) Auth(string) (sasl.Server, error) {
	return sasl.NewPlainServer(func(_, user, pass string) error {
		if s.users[user] == nil || pass != password {
			return smtp.ErrAuthFailed
		}
		s.login = user
		return nil
	}), nil
}

func (s *session) Mail(string, *smtp.MailOptions) error {
	if s.login == "" {
		return smtp.ErrAuthRequired
	}
	return nil
}

func (s *session) Rcpt(to string, _ *smtp.RcptOptions) error {
	s.to = append(s.to, strings.ToLower(to))
	return nil
}

func (s *session) Data(r io.Reader) error {
	raw, err := io.ReadAll(r)
	if err != nil {
		return err
	}
	// Gmail keeps a copy of everything sent through it.
	if _, err := s.users[s.login].Append("Sent", literal{bytes.NewReader(raw)},
		&imap.AppendOptions{Time: time.Now(), Flags: []imap.Flag{imap.FlagSeen}}); err != nil {
		return err
	}
	for _, to := range s.to {
		if user := s.users[to]; user != nil {
			_, err := user.Append("INBOX", literal{bytes.NewReader(raw)},
				&imap.AppendOptions{Time: time.Now()})
			if err != nil {
				return err
			}
		}
	}
	return nil
}

func (s *session) Reset()        { s.to = nil }
func (s *session) Logout() error { return nil }

// literal gives a byte reader the size IMAP APPEND needs.
type literal struct{ *bytes.Reader }

func (l literal) Size() int64 { return l.Reader.Size() }
