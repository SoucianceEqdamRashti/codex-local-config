# HTTP test boundaries

Use HttpClient for ordinary consumer behavior and wire-representable values. It may omit an explicit empty header or canonicalize a weak ETag prefix before the server observes it. Confirm the value at the boundary under test before attributing a lexical failure to the application.

For exact parsed header values, use ASP.NET Core TestServer and set the request headers directly.

```csharp
var context = await factory.Server.SendAsync(context =>
{
    context.Request.Method = HttpMethods.Get;
    context.Request.Path = "/example";
    context.Request.Headers["If-Match"] = new StringValues("w/\"tag\"");
}, cancellationToken);
```

This reaches the application's middleware with the supplied parsed value. Use a real server and transport for behavior that depends on HTTP parsing, framing, intermediaries or routing across a network boundary. Keep endpoint tests for middleware, authentication, serialization and effects. A pure-parser property can cover lexical invariants at lower cost when its oracle and input domain match the guarantee, with representative integration assertions establishing how the parser is called.
