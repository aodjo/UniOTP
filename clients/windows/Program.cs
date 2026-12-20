using System;
using System.IO;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.Wpf;

namespace UniOTP;

sealed class Program : Window
{
    const string Origin = "https://uniotp.invalid/";
    const string Home = Origin + "index.html";
    const string Releases = "https://api.github.com/repos/aodjo/UniOTP/releases?per_page=20";
    const string Endpoint = "https://uniotp-sync.aod-jo.workers.dev/v1/vault";
    static readonly string Folder = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "UniOTP");
    static readonly string FileName = Path.Combine(Folder, "vault.bin");
    static readonly HttpClient Client = new(new HttpClientHandler { AllowAutoRedirect = false, UseCookies = false })
        { Timeout = TimeSpan.FromSeconds(18), MaxResponseContentBufferSize = 262144 };
    readonly WebView2 browser = new();

    [STAThread]
    static void Main()
    {
        using var instance = new Mutex(true, @"Local\UniOTP.Desktop", out var first);
        if (!first) { MessageBox.Show("UniOTP가 이미 실행 중이에요."); return; }
        new Application().Run(new Program());
    }

    Program()
    {
        Title = "UniOTP";
        Width = 470; Height = 700; MinWidth = 360; MinHeight = 480;
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        Content = browser;
        Loaded += async (_, _) =>
        {
            try
            {
                Directory.CreateDirectory(Folder);
                var env = await CoreWebView2Environment.CreateAsync(null, Path.Combine(Folder, "WebView"));
                await browser.EnsureCoreWebView2Async(env);
                var core = browser.CoreWebView2;
                var settings = core.Settings;
                settings.AreDevToolsEnabled = false;
                settings.AreDefaultContextMenusEnabled = false;
                settings.AreBrowserAcceleratorKeysEnabled = false;
                settings.AreHostObjectsAllowed = false;
                settings.IsGeneralAutofillEnabled = false;
                settings.IsPasswordAutosaveEnabled = false;
                settings.IsStatusBarEnabled = false;
                core.NavigationStarting += (_, e) => e.Cancel = e.Uri != Home;
                core.NewWindowRequested += (_, e) => e.Handled = true;
                core.DownloadStarting += (_, e) => e.Cancel = true;
                core.PermissionRequested += (_, e) =>
                {
                    e.SavesInProfile = false;
                    e.State = (e.Uri == Home || e.Uri == Origin) && core.Source == Home && e.PermissionKind == CoreWebView2PermissionKind.Camera
                        ? CoreWebView2PermissionState.Allow : CoreWebView2PermissionState.Deny;
                };
                core.AddWebResourceRequestedFilter("*", CoreWebView2WebResourceContext.All,
                    CoreWebView2WebResourceRequestSourceKinds.All);
                core.WebResourceRequested += (_, e) =>
                {
                    var uri = e.Request.Uri;
                    var file = uri.StartsWith(Origin, StringComparison.Ordinal) ? uri[Origin.Length..] : "";
                    string? mime = file switch {
                        "index.html" => "text/html; charset=utf-8", "main.js" => "text/javascript",
                        "style.css" => "text/css", "icon.png" => "image/png", "licenses.txt" => "text/plain",
                        _ => null
                    };
                    var stream = mime == null ? null : Assembly.GetExecutingAssembly().GetManifestResourceStream("ui." + file);
                    e.Response = stream == null ? env.CreateWebResourceResponse(null, 403, "Forbidden", "")
                        : env.CreateWebResourceResponse(stream, 200, "OK", "Content-Type: " + mime + "\r\nCache-Control: no-store");
                };
                core.WebMessageReceived += Message;
                core.Navigate(Home);
            }
            catch
            {
                MessageBox.Show("앱을 열 수 없어요. Microsoft Edge WebView2 런타임 설치와 저장 폴더를 확인해 주세요.");
                Close();
            }
        };
        StateChanged += (_, _) =>
        {
            if (WindowState == WindowState.Minimized && browser.CoreWebView2?.Source == Home)
                _ = browser.CoreWebView2.ExecuteScriptAsync("window.hideApp?.()");
        };
        Closed += (_, _) => browser.Dispose();
    }

    async void Message(object? sender, CoreWebView2WebMessageReceivedEventArgs e)
    {
        if (e.Source != Home || browser.CoreWebView2?.Source != Home) return;
        int id = 0;
        string reply;
        try
        {
            using var json = JsonDocument.Parse(e.WebMessageAsJson);
            var args = json.RootElement;
            id = args.GetProperty("id").GetInt32();
            object? value = args.GetProperty("op").GetString() switch
            {
                "buildInfo" => new {
                    version = Assembly.GetExecutingAssembly().GetName().Version!.ToString(3),
                    platform = RuntimeInformation.ProcessArchitecture == Architecture.Arm64 ? "Windows-arm64" : "Windows-x64"
                },
                "releases" => await GetReleases(),
                "openRelease" => OpenRelease(args.GetProperty("tag").GetString()!),
                "load" => Read(),
                "save" => Save(args.GetProperty("data").GetString()!),
                "copy" => Copy(args.GetProperty("text").GetString()!),
                "request" => await Request(args),
                _ => throw new InvalidOperationException()
            };
            reply = JsonSerializer.Serialize(new { id, value });
        }
        catch { reply = JsonSerializer.Serialize(new { id, error = true }); }
        if (IsLoaded && browser.CoreWebView2?.Source == Home) browser.CoreWebView2.PostWebMessageAsJson(reply);
    }

    static string? Read()
    {
        try
        {
            var data = ProtectedData.Unprotect(File.ReadAllBytes(FileName), null, DataProtectionScope.CurrentUser);
            return Encoding.UTF8.GetString(data);
        }
        catch (FileNotFoundException) { return null; }
    }

    static bool Save(string text)
    {
        var data = ProtectedData.Protect(Encoding.UTF8.GetBytes(text), null, DataProtectionScope.CurrentUser);
        var temp = FileName + ".tmp";
        using (var file = File.Create(temp)) { file.Write(data); file.Flush(true); }
        File.Move(temp, FileName, true);
        return true;
    }

    [DllImport("user32.dll")]
    static extern uint GetClipboardSequenceNumber();

    static bool Copy(string text)
    {
        Clipboard.SetText(text);
        _ = ClearLater(GetClipboardSequenceNumber());
        return true;
    }

    static async Task ClearLater(uint sequence)
    {
        await Task.Delay(TimeSpan.FromSeconds(30));
        try { if (sequence != 0 && GetClipboardSequenceNumber() == sequence) Clipboard.Clear(); }
        catch (ExternalException) { }
    }

    static async Task<string> GetReleases()
    {
        using var request = new HttpRequestMessage(HttpMethod.Get, Releases);
        request.Headers.UserAgent.ParseAdd("UniOTP");
        request.Headers.Accept.ParseAdd("application/vnd.github+json");
        using var response = await Client.SendAsync(request, HttpCompletionOption.ResponseHeadersRead);
        response.EnsureSuccessStatusCode();
        await response.Content.LoadIntoBufferAsync(2097152);
        return await response.Content.ReadAsStringAsync();
    }

    static bool OpenRelease(string tag)
    {
        if (!System.Text.RegularExpressions.Regex.IsMatch(tag, @"\Av?[0-9]{1,9}\.[0-9]{1,9}\.[0-9]{1,9}\z"))
            throw new ArgumentException();
        var url = "https://github.com/aodjo/UniOTP/releases/tag/" + tag;
        System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(url) { UseShellExecute = true });
        return true;
    }

    static async Task<object> Request(JsonElement args)
    {
        bool accountAPI = args.TryGetProperty("action", out var operation);
        var method = accountAPI ? "POST" : args.GetProperty("method").GetString();
        if (method is not ("GET" or "PUT" or "POST")) throw new ArgumentException();
        string path = accountAPI ? operation.GetString()! : "";
        if (accountAPI && !System.Text.RegularExpressions.Regex.IsMatch(path, "^[a-z]+$")) throw new ArgumentException();
        using var request = new HttpRequestMessage(new HttpMethod(method), accountAPI
            ? Endpoint.Replace("/vault", "/account/") + path : Endpoint);
        if (args.TryGetProperty("session", out var session)) request.Headers.Add("X-UniOTP-Session", session.GetString());
        if (accountAPI)
        {
            request.Content = new StringContent(args.GetProperty("payload").GetRawText(), Encoding.UTF8, "application/json");
            using var result = await Client.SendAsync(request);
            return new { status = (int)result.StatusCode, data = await result.Content.ReadAsStringAsync() };
        }
        if (!args.TryGetProperty("session", out _)) throw new ArgumentException();
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", args.GetProperty("token").GetString());
        var revision = args.GetProperty("revision").GetInt64();
        if (revision > 0) request.Headers.Add(method == "GET" ? "If-None-Match" : "If-Match", $"\"{revision}\"");
        if (method != "GET")
        {
            request.Content = new ByteArrayContent(args.GetProperty("body").GetBytesFromBase64());
            request.Content.Headers.ContentType = new MediaTypeHeaderValue("application/octet-stream");
        }
        using var response = await Client.SendAsync(request);
        var data = await response.Content.ReadAsByteArrayAsync();
        return new { status = (int)response.StatusCode, tag = response.Headers.ETag?.ToString(), body = Convert.ToBase64String(data) };
    }
}
