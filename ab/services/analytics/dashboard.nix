{
  lib,
  pkgs,
}: {
  title,
  reports,
  boardPath ? null,
  managePath ? null,
}: let
  inherit (lib) escapeXML optionalString;
  link = href: label: ''<a href="${escapeXML href}">${escapeXML label}</a>'';
  page = pkgs.writeText "analytics-index.html" ''
    <!doctype html>
    <html lang="en">
      <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>${escapeXML title} · Website analytics</title>
        <link rel="stylesheet" href="/dashboard.css">
      </head>
      <body>
        <main>
          <header>
            <h1>${escapeXML title}</h1>
            ${optionalString (managePath != null) (link managePath "Manage")}
          </header>
          <nav aria-label="Website reports">
            <h2>Website reports</h2>
            <ul>
              ${lib.concatMapStringsSep "\n" (report: "<li>${link report.href report.label}</li>") reports}
            </ul>
          </nav>
          ${optionalString (boardPath != null) ''
      <section aria-labelledby="overview">
        <header>
          <h2 id="overview">Overview</h2>
          ${link boardPath "Open full overview"}
        </header>
        <iframe title="Website analytics overview" src="${escapeXML boardPath}"></iframe>
      </section>
    ''}
        </main>
      </body>
    </html>
  '';
in
  pkgs.linkFarm "analytics-dashboard-index" {
    "index.html" = page;
    "dashboard.css" = ./dashboard.css;
  }
