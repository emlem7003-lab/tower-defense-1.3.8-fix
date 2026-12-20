package com.emlem.tdfix;

import android.content.Context;
import android.system.Os;
import android.util.Log;

import java.io.BufferedInputStream;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * Makes Com2uS Tower Defense self-contained:
 *  1. creates a short symlink to the APK (/data/data/<package>/a), because the native engine
 *     cannot open the long modern APK path;
 *  2. runs a tiny stand-in for the dead Com2uS hub server on 127.0.0.1:8080.
 * Called once from MainActivity.onCreate. Logcat tag: "tdfix".
 */
public final class LocalHub {
    private static final String TAG = "tdfix";
    private static final int PORT = 8080;
    private static final Pattern TYPE = Pattern.compile("type='([^']+)'");

    private static final String[][] LOGIN_FIELDS = {
        {"result", "100"}, {"resultmsg", "100|OK"}, {"sessionkey", "localsession123"},
        {"uid", "10001"}, {"did", "10001"}, {"email", "player@example.com"},
        {"nickname", "player"}, {"phonenumber", ""}, {"country", "US"},
        {"pubavatar", "0"}, {"privavatar", "0"}, {"comment", ""}, {"auth", "1"},
        {"cash", "0"}, {"birthday", "19900101"}, {"gender", "0"}, {"bloodtype", "0"},
        {"customdata", "0"}, {"market", "google"},
    };

    private static boolean started;

    private LocalHub() {}

    public static synchronized void start(Context ctx) {
        if (started) {
            return;
        }
        started = true;
        makeApkLink(ctx);
        Thread t = new Thread(new Runnable() {
            @Override
            public void run() {
                serve();
            }
        }, "tdfix-hub");
        t.setDaemon(true);
        t.start();
    }

    private static void makeApkLink(Context ctx) {
        String link = "/data/data/" + ctx.getPackageName() + "/a";
        String target = ctx.getApplicationInfo().sourceDir;
        try {
            new File(link).delete();
            Os.symlink(target, link);
            Log.i(TAG, "apk link " + link + " -> " + target);
        } catch (Exception e) {
            Log.e(TAG, "could not create apk link " + link, e);
        }
    }

    private static void serve() {
        ServerSocket ss = null;
        try {
            ss = new ServerSocket();
            ss.setReuseAddress(true);
            ss.bind(new InetSocketAddress(InetAddress.getByName("127.0.0.1"), PORT));
            Log.i(TAG, "hub listening on 127.0.0.1:" + PORT);
            while (true) {
                final Socket s = ss.accept();
                Thread h = new Thread(new Runnable() {
                    @Override
                    public void run() {
                        handle(s);
                    }
                }, "tdfix-req");
                h.setDaemon(true);
                h.start();
            }
        } catch (Exception e) {
            Log.e(TAG, "hub server stopped", e);
        } finally {
            if (ss != null) {
                try {
                    ss.close();
                } catch (IOException ignored) {
                }
            }
        }
    }

    private static String readLine(InputStream in) throws IOException {
        ByteArrayOutputStream b = new ByteArrayOutputStream();
        int c;
        while ((c = in.read()) != -1 && c != '\n') {
            if (c != '\r') {
                b.write(c);
            }
        }
        if (c == -1 && b.size() == 0) {
            return null;
        }
        return b.toString("UTF-8");
    }

    private static void handle(Socket s) {
        try {
            s.setSoTimeout(15000);
            InputStream in = new BufferedInputStream(s.getInputStream());
            String requestLine = readLine(in);
            if (requestLine == null) {
                return;
            }
            int len = 0;
            String line;
            while ((line = readLine(in)) != null && !line.isEmpty()) {
                int i = line.indexOf(':');
                if (i > 0 && line.substring(0, i).trim().equalsIgnoreCase("Content-Length")) {
                    try {
                        len = Integer.parseInt(line.substring(i + 1).trim());
                    } catch (NumberFormatException ignored) {
                        len = 0;
                    }
                }
            }
            byte[] body = new byte[Math.max(0, len)];
            int off = 0;
            while (off < body.length) {
                int n = in.read(body, off, body.length - off);
                if (n < 0) {
                    break;
                }
                off += n;
            }
            String text = new String(body, 0, off, "UTF-8");
            Matcher m = TYPE.matcher(text);
            String type = m.find() ? m.group(1) : "unknown";
            Log.i(TAG, requestLine + "  type=" + type);

            byte[] reply = reply(type).getBytes("UTF-8");
            OutputStream out = s.getOutputStream();
            String head = "HTTP/1.0 200 OK\r\n"
                + "Content-Type: text/xml; charset=utf-8\r\n"
                + "Content-Length: " + reply.length + "\r\n"
                + "Connection: close\r\n\r\n";
            out.write(head.getBytes("UTF-8"));
            out.write(reply);
            out.flush();
        } catch (Exception e) {
            Log.e(TAG, "request failed", e);
        } finally {
            try {
                s.close();
            } catch (IOException ignored) {
            }
        }
    }

    private static String reply(String type) {
        boolean login = type.equals("login") || type.equals("sessionkey_login")
            || type.equals("temp_join") || type.equals("userinfo");
        StringBuilder sb = new StringBuilder();
        sb.append("<?xml version='1.0' encoding='UTF-8'?><com2ushub type='")
          .append(type).append("' ver='1.0.0' lang='eng'>");
        if (login) {
            for (String[] kv : LOGIN_FIELDS) {
                sb.append('<').append(kv[0]).append('>').append(kv[1])
                  .append("</").append(kv[0]).append('>');
            }
        } else {
            sb.append("<result>100</result>");
        }
        return sb.append("</com2ushub>").toString();
    }
}
