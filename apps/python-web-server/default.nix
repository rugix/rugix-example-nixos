# Call with the target platform's package set and a `mkComposeBundle` built for
# the build machine, as returned by `rugix.lib.mkComposeBundle`.
{
  stdenv,
  dockerTools,
  formats,
  python3Minimal,
  mkComposeBundle,
  version,
}:
let
  name = "python-web-server";
  port = 8080;
  python = python3Minimal.interpreter;

  image = dockerTools.buildLayeredImage {
    inherit name;
    tag = version;
    config = {
      Cmd = [
        python
        "${./server.py}"
      ];
      Env = [ "APP_VERSION=${version}" ];
    };
  };

  component = (formats.toml { }).generate "${name}-component.toml" {
    id = "app.${name}";
    inherit version;
    requires = [
      {
        id = "runtime.docker-compose";
        version = ">=2.20";
      }
    ];
    claims = [ { id = "network.tcp.${toString port}"; } ];
  };
in
mkComposeBundle {
  inherit name version;
  platform = "linux/${stdenv.hostPlatform.go.GOARCH}";
  images.server = image;
  compose.services.server = {
    image = "${image.imageName}:${image.imageTag}";
    restart = "unless-stopped";
    init = true;
    read_only = true;
    security_opt = [ "no-new-privileges:true" ];
    cap_drop = [ "ALL" ];
    # The server starts as root to count the start, then switches users.
    cap_add = [
      "SETUID"
      "SETGID"
    ];
    tmpfs = [ "/tmp:size=16m" ];
    ports = [ "127.0.0.1:${toString port}:${toString port}" ];
    volumes = [ "\${RUGIX_APP_DATA_DIR}:/data" ];
    healthcheck = {
      test = [
        "CMD"
        python
        "-c"
        "import urllib.request; urllib.request.urlopen('http://127.0.0.1:${toString port}/status', timeout=2)"
      ];
      # Rugix waits for the first passing check, which runs one interval after
      # the container starts, so a longer interval slows every installation.
      interval = "10s";
      timeout = "3s";
      retries = 3;
      start_period = "30s";
    };
  };
  components = [ component ];
  metadata = {
    label = "Python Web Server";
    summary = "Status page with the app version and a persistent start count.";
  };
}
