using System.Net;
using System.Security.Cryptography;
using System.Text;
using Microsoft.AspNetCore.Mvc.Testing;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Configuration;
using Microsoft.AspNetCore.TestHost;
using Event = Stripe.Event;
using Xunit;

public class WebhookTests : IDisposable
{
    const string Secret = "whsec_test_secret";
    readonly string _db = Path.Combine(Path.GetTempPath(), $"wh-{Guid.NewGuid():N}.db");
    readonly WebApplicationFactory<Program> _factory;

    public WebhookTests() => _factory = new WebApplicationFactory<Program>().WithWebHostBuilder(b =>
        b.UseSetting("Stripe:WebhookSecret", Secret)
         .UseSetting("ConnectionStrings:Default", $"Data Source={_db}"));

    public void Dispose() { _factory.Dispose(); try { File.Delete(_db); } catch { } }

    static string EventJson(string id) => """
    {"id":"__ID__","object":"event","api_version":"2020-08-27","created":1700000000,"livemode":false,
     "type":"invoice.paid","data":{"object":{"id":"in_1","object":"invoice","customer":"cus_1"}}}
    """.Replace("__ID__", id);

    static HttpRequestMessage Signed(string json, string secret = Secret, int ageSeconds = 0)
    {
        var t = DateTimeOffset.UtcNow.ToUnixTimeSeconds() - ageSeconds;
        var sig = Convert.ToHexString(new HMACSHA256(Encoding.UTF8.GetBytes(secret))
            .ComputeHash(Encoding.UTF8.GetBytes($"{t}.{json}"))).ToLowerInvariant();
        var req = new HttpRequestMessage(HttpMethod.Post, "/stripe/webhook") { Content = new StringContent(json, Encoding.UTF8, "application/json") };
        req.Headers.Add("Stripe-Signature", $"t={t},v1={sig}");
        return req;
    }

    int PaidInvoices()
    {
        using var scope = _factory.Services.CreateScope();
        return scope.ServiceProvider.GetRequiredService<AppDb>().Subscriptions.Single(s => s.Id == "cus_1").PaidInvoices;
    }

    [Fact]
    public async Task Webhook_SameEventDeliveredTwice_ProcessedOnce()
    {
        var c = _factory.CreateClient();
        var json = EventJson("evt_1");
        Assert.Equal(HttpStatusCode.OK, (await c.SendAsync(Signed(json))).StatusCode);
        Assert.Equal(HttpStatusCode.OK, (await c.SendAsync(Signed(json))).StatusCode);
        Assert.Equal(1, PaidInvoices());
    }

    [Fact]
    public async Task Webhook_TwoSimultaneousDeliveries_ProcessedOnce()
    {
        // Stripe can deliver the same event twice at the same time, not only one after the other. Both requests are
        // signed and sent before either is awaited, so the second one cannot rely on the first one having finished:
        // the guarantee has to come from the insert of the event id and the work sharing one transaction.
        var c = _factory.CreateClient();
        var json = EventJson("evt_concurrent");
        var first = c.SendAsync(Signed(json));
        var second = c.SendAsync(Signed(json));

        var responses = await Task.WhenAll(first, second);

        Assert.All(responses, r => Assert.Equal(HttpStatusCode.OK, r.StatusCode));
        Assert.Equal(1, PaidInvoices());
    }

    [Fact]
    public async Task Webhook_DifferentEvents_BothProcessed()
    {
        var c = _factory.CreateClient();
        await c.SendAsync(Signed(EventJson("evt_a")));
        await c.SendAsync(Signed(EventJson("evt_b")));
        Assert.Equal(2, PaidInvoices());
    }

    [Fact]
    public async Task Webhook_BadSignature_Returns400()
    {
        var c = _factory.CreateClient();
        var r = await c.SendAsync(Signed(EventJson("evt_x"), "whsec_wrong"));
        Assert.Equal(HttpStatusCode.BadRequest, r.StatusCode);
    }

    [Fact]
    public async Task Webhook_OldTimestamp_Returns400()
    {
        var c = _factory.CreateClient();
        var r = await c.SendAsync(Signed(EventJson("evt_old"), ageSeconds: 3600));
        Assert.Equal(HttpStatusCode.BadRequest, r.StatusCode);
    }

    [Fact]
    public async Task Webhook_HandlerFailsOnce_RollsBackThenRetrySucceeds()
    {
        var calls = new int[1];
        var factory = _factory.WithWebHostBuilder(b => b.ConfigureTestServices(s =>
            s.AddScoped<IEventHandler>(sp => new FlakyHandler(sp.GetRequiredService<AppDb>(), calls))));
        var c = factory.CreateClient();
        var json = EventJson("evt_flaky");

        var first = await c.SendAsync(Signed(json));    // handler throws after doing its work
        var second = await c.SendAsync(Signed(json));   // Stripe retries the same event

        Assert.Equal(HttpStatusCode.InternalServerError, first.StatusCode);
        Assert.Equal(HttpStatusCode.OK, second.StatusCode);
        Assert.Equal(1, PaidInvoices());                // the failed attempt was rolled back
    }
}

class FlakyHandler(AppDb db, int[] calls) : IEventHandler
{
    public async Task HandleAsync(Event e)
    {
        await new InvoiceEventHandler(db).HandleAsync(e);
        if (Interlocked.Increment(ref calls[0]) == 1) throw new InvalidOperationException("boom");
    }
}
