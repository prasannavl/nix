{
  lib,
  support,
}: {
  vectorAgent.module = ./vector-agent.nix;
  vectorHub.settings = import ./vector-hub.nix {inherit lib;};
  nginxAgent = import ./nginx-agent.nix {inherit lib support;};
  dashboards.websiteRequests = import ./dashboards/website-requests.nix;
}
