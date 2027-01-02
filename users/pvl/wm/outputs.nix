let
  # Niri and Kanshi take the combined identity; Noctalia matches one field.
  monitor = make: model: serial: settings:
    settings
    // {
      name = "${make} ${model} ${serial}";
      model = model;
    };
  a1 = monitor "BOE" "NE140QDM-NX7" "Unknown" {
    mode = "2560x1600@165Hz";
    scale = "1.25";
    scaleFilter = "nearest";
    subpixel = "rgb";
    transform = "normal";
    vrr = true;
  };

  l5 = monitor "BOE" "0x0998" "Unknown" {
    mode = "1920x1080@165.004Hz";
    scale = "1";
    scaleFilter = "nearest";
    subpixel = "rgb";
    transform = "normal";
    vrr = true;
  };

  lg-uw3840 = monitor "LG Electronics" "LG ULTRAWIDE" "506NTQDDR844" {
    mode = "3840x1600@144.05Hz";
    scale = "1";
    scaleFilter = "nearest";
    subpixel = "rgb";
    transform = "normal";
    vrr = true;
  };
in {
  all = [
    a1
    l5
    lg-uw3840
  ];

  inherit a1 l5 lg-uw3840;

  # Hosts for the fixed workspaces; first connected entry wins.
  priorityOutputs = [
    lg-uw3840
  ];
}
