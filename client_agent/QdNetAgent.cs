using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Net;
using System.Net.Http;
using System.Text;
using System.Threading;
using System.Web.Script.Serialization;

namespace QDSoulsMessagesAgent
{
    internal static class Program
    {
        private static readonly JavaScriptSerializer Json = new JavaScriptSerializer { MaxJsonLength = 1048576 };
        private static readonly int MyPid = Process.GetCurrentProcess().Id;
        private static string _ipcDir = "";
        private static string _logPath = "";

        [STAThread]
        private static int Main(string[] args)
        {
            ServicePointManager.SecurityProtocol = SecurityProtocolType.Tls12 | (SecurityProtocolType)3072;

            string ipcDir = Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                "QDSoulsMessages",
                "ipc"
            );
            bool watchGame = false;

            for (int i = 0; i < args.Length; i++)
            {
                if (args[i] == "--ipc" && i + 1 < args.Length)
                {
                    ipcDir = args[++i];
                }
                else if (args[i] == "--watch-game")
                {
                    watchGame = true;
                }
            }

            _ipcDir = Path.GetFullPath(ipcDir).TrimEnd('\\', '/');
            Directory.CreateDirectory(_ipcDir);
            _logPath = Path.Combine(_ipcDir, "agent.log");
            TrimLogFile();

            Log("startup pid=" + MyPid + " args=" + string.Join(" ", args));

            // Heartbeat-based singleton: a stale heartbeat never blocks a fresh agent.
            if (HeartbeatFresh(5))
            {
                Log("another agent is alive; exit");
                return 0;
            }
            WriteHeartbeat();
            Thread.Sleep(150);
            if (!HeartbeatBelongsToUs())
            {
                Log("lost heartbeat race; exit");
                return 0;
            }

            var handler = new HttpClientHandler
            {
                AutomaticDecompression = DecompressionMethods.GZip | DecompressionMethods.Deflate
            };

            using (var http = new HttpClient(handler) { Timeout = TimeSpan.FromSeconds(6) })
            {
                http.DefaultRequestHeaders.UserAgent.ParseAdd("QDSoulsMessagesAgent/2.0");
                DateTime? gameAbsentSince = null;
                DateTime lastGameCheck = DateTime.MinValue;
                DateTime lastHeartbeat = DateTime.MinValue;
                bool? lastRunning = null;

                while (true)
                {
                    try
                    {
                        ProcessPendingRequests(http);
                    }
                    catch (Exception ex)
                    {
                        Log("loop error: " + ex.GetBaseException().Message);
                    }

                    if ((DateTime.UtcNow - lastHeartbeat).TotalSeconds >= 1.0)
                    {
                        WriteHeartbeat();
                        lastHeartbeat = DateTime.UtcNow;
                    }

                    if (watchGame && (DateTime.UtcNow - lastGameCheck).TotalSeconds >= 1.0)
                    {
                        lastGameCheck = DateTime.UtcNow;
                        bool running = IsGameRunning();
                        if (lastRunning == null || lastRunning.Value != running)
                        {
                            Log("game running=" + running);
                            lastRunning = running;
                        }
                        if (running)
                        {
                            gameAbsentSince = null;
                        }
                        else
                        {
                            if (gameAbsentSince == null)
                            {
                                gameAbsentSince = DateTime.UtcNow;
                            }
                            else if ((DateTime.UtcNow - gameAbsentSince.Value).TotalSeconds >= 10.0)
                            {
                                Log("game absent for 10s; exit");
                                break;
                            }
                        }
                    }

                    Thread.Sleep(40);
                }
            }

            return 0;
        }

        private static void TrimLogFile()
        {
            try
            {
                FileInfo fi = new FileInfo(_logPath);
                if (fi.Exists && fi.Length > 1048576)
                {
                    File.Delete(_logPath);
                }
            }
            catch
            {
            }
        }

        private static void Log(string msg)
        {
            try
            {
                string line = DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss.fff") + " [agent] " + msg + Environment.NewLine;
                File.AppendAllText(_logPath, line, new UTF8Encoding(false));
            }
            catch
            {
            }
        }

        private static long UnixNow()
        {
            return (long)(DateTime.UtcNow - new DateTime(1970, 1, 1, 0, 0, 0, DateTimeKind.Utc)).TotalSeconds;
        }

        private static string HeartbeatPath()
        {
            return Path.Combine(_ipcDir, "agent.heartbeat");
        }

        private static bool HeartbeatFresh(int maxAgeSec)
        {
            try
            {
                string path = HeartbeatPath();
                if (!File.Exists(path)) return false;
                string raw = File.ReadAllText(path).Trim();
                int idx = raw.LastIndexOf(':');
                string tsPart = idx >= 0 ? raw.Substring(idx + 1) : raw;
                long ts;
                if (!long.TryParse(tsPart, out ts)) return false;
                long now = UnixNow();
                return now >= ts && (now - ts) <= maxAgeSec;
            }
            catch
            {
                return false;
            }
        }

        private static void WriteHeartbeat()
        {
            try
            {
                string path = HeartbeatPath();
                string tmp = path + ".tmp";
                File.WriteAllText(tmp, MyPid.ToString() + ":" + UnixNow().ToString(), new UTF8Encoding(false));
                if (File.Exists(path)) File.Delete(path);
                File.Move(tmp, path);
            }
            catch
            {
            }
        }

        private static bool HeartbeatBelongsToUs()
        {
            try
            {
                string raw = File.ReadAllText(HeartbeatPath()).Trim();
                return raw.StartsWith(MyPid.ToString() + ":");
            }
            catch
            {
                return false;
            }
        }

        private static bool IsGameRunning()
        {
            try
            {
                Process[] procs = Process.GetProcessesByName("QueensDomain-Win64-Shipping");
                bool any = procs != null && procs.Length > 0;
                if (procs != null)
                {
                    foreach (var p in procs) p.Dispose();
                }
                return any;
            }
            catch (Exception ex)
            {
                Log("IsGameRunning error: " + ex.GetBaseException().Message);
                return true;
            }
        }

        private static void ProcessPendingRequests(HttpClient http)
        {
            string[] files = Directory.GetFiles(_ipcDir, "req_*.json");
            if (files.Length == 0) return;
            Array.Sort(files, StringComparer.OrdinalIgnoreCase);

            foreach (string reqPath in files)
            {
                string reqId = Path.GetFileNameWithoutExtension(reqPath);
                if (reqId.StartsWith("req_", StringComparison.OrdinalIgnoreCase))
                {
                    reqId = reqId.Substring(4);
                }

                string raw;
                try
                {
                    raw = File.ReadAllText(reqPath, Encoding.UTF8);
                }
                catch (IOException)
                {
                    continue;
                }
                catch (UnauthorizedAccessException)
                {
                    continue;
                }

                var res = new Dictionary<string, object>
                {
                    { "id", reqId },
                    { "ok", false },
                    { "status", 0 },
                    { "body", "" },
                    { "error", "" }
                };

                string methodStr = "GET";
                string url = "";
                try
                {
                    var reqObj = Json.Deserialize<Dictionary<string, object>>(raw);
                    if (reqObj == null) throw new Exception("empty_request");

                    if (reqObj.ContainsKey("id") && reqObj["id"] != null)
                    {
                        reqId = Convert.ToString(reqObj["id"]);
                        res["id"] = reqId;
                    }

                    methodStr = (reqObj.ContainsKey("method") ? Convert.ToString(reqObj["method"]) : "GET").ToUpperInvariant();
                    url = reqObj.ContainsKey("url") ? Convert.ToString(reqObj["url"]) : "";
                    if (string.IsNullOrEmpty(url)) throw new Exception("missing_url");

                    var msg = new HttpRequestMessage(new HttpMethod(methodStr), url);
                    if (reqObj.ContainsKey("player_id") && reqObj["player_id"] != null)
                    {
                        string pid = Convert.ToString(reqObj["player_id"]);
                        if (!string.IsNullOrEmpty(pid)) msg.Headers.TryAddWithoutValidation("X-QD-Player-Id", pid);
                    }
                    if (reqObj.ContainsKey("player_token") && reqObj["player_token"] != null)
                    {
                        string ptok = Convert.ToString(reqObj["player_token"]);
                        if (!string.IsNullOrEmpty(ptok)) msg.Headers.TryAddWithoutValidation("X-QD-Player-Token", ptok);
                    }

                    if (reqObj.ContainsKey("body") && reqObj["body"] != null && (methodStr == "POST" || methodStr == "PATCH" || methodStr == "PUT"))
                    {
                        string bodyText = reqObj["body"] is string
                            ? (string)reqObj["body"]
                            : Json.Serialize(reqObj["body"]);
                        msg.Content = new StringContent(bodyText, Encoding.UTF8, "application/json");
                    }

                    using (msg)
                    using (HttpResponseMessage resp = http.SendAsync(msg).GetAwaiter().GetResult())
                    {
                        int code = (int)resp.StatusCode;
                        string respBody = resp.Content.ReadAsStringAsync().GetAwaiter().GetResult();
                        res["status"] = code;
                        res["body"] = respBody ?? "";
                        res["ok"] = (code >= 200 && code < 300);
                        res["error"] = (code >= 200 && code < 300) ? "" : ("http_" + code);
                        Log("req " + methodStr + " " + url + " -> " + code);
                    }
                }
                catch (Exception ex)
                {
                    res["ok"] = false;
                    res["status"] = 0;
                    res["error"] = ex.GetBaseException().Message;
                    Log("req " + methodStr + " " + url + " FAIL " + ex.GetBaseException().Message);
                }

                try
                {
                    string safeId = SanitizeFileToken(reqId);
                    string resTmp = Path.Combine(_ipcDir, "res_" + safeId + ".tmp");
                    string resFinal = Path.Combine(_ipcDir, "res_" + safeId + ".json");
                    File.WriteAllText(resTmp, Json.Serialize(res), new UTF8Encoding(false));
                    if (File.Exists(resFinal)) File.Delete(resFinal);
                    File.Move(resTmp, resFinal);
                }
                catch
                {
                    // Ignore write error; caller handles timeout
                }

                try
                {
                    File.Delete(reqPath);
                }
                catch
                {
                }
            }
        }

        private static string SanitizeFileToken(string s)
        {
            if (string.IsNullOrEmpty(s)) return "0";
            var sb = new StringBuilder(s.Length);
            foreach (char c in s)
            {
                if ((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_' || c == '-')
                {
                    sb.Append(c);
                }
            }
            return sb.Length > 0 ? sb.ToString() : "0";
        }
    }
}
