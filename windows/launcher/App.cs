using System;
using System.IO;
using System.Collections.Generic;
using System.Text.RegularExpressions;
using System.Diagnostics;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Markup;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;

[assembly: AssemblyTitle("FernetLarp")]
[assembly: AssemblyVersion("1.0.0.0")]

internal static class FernetLarp {
    static readonly string Root = AppDomain.CurrentDomain.BaseDirectory;
    static string Local(string path) { return Path.Combine(Root, path); }
    static readonly string Script = Local(@"bin\launch-prueba.ps1");
    static readonly string Game = Local("game-dir.txt");
    static readonly string Options = Local("options.ini");
    static readonly string[] keys={"resolution","frame_rate","fsr","generation","shadows","threads","stream_budget","headroom"};
    static readonly string[] titles={"Resolución","Límite de FPS","Escalado FSR","Generación de cuadros","Sombras dinámicas RT","Hilos de compilación","Streaming de texturas y geometría","Margen adaptativo"};
    static readonly string[][] values={
        new[]{"1920x1080","1600x900","1280x720","2560x1440","3840x2160"}, new[]{"30","40","60"},
        new[]{"performance","balanced","quality","native","off"},new[]{"off","2x"},new[]{"off","on"},
        new[]{"auto","1","2","3","4","5","6","7","8"},new[]{"2304","1792","2048","2560","2816","3072","default"},new[]{"off","on"}};
    static readonly string[][] labels={
        new[]{"1920 × 1080","1600 × 900","1280 × 720","2560 × 1440","3840 × 2160"}, new[]{"30 FPS","40 FPS","60 FPS"},
        new[]{"Rendimiento","Equilibrado","Calidad","Nativo","Desactivado"},new[]{"Desactivada","FSR ×2"},new[]{"Desactivadas","Activadas"},
        new[]{"Automático","1","2","3","4","5","6","7","8"},new[]{"2304 MiB","1792 MiB","2048 MiB","2560 MiB","2816 MiB","3072 MiB","Automático"},new[]{"Desactivado","Hasta +256 MiB"}};
    static int[] saved=new int[8], draft=new int[8];
    static readonly Button[] fields=new Button[8];
    const string TitleFile = "game_scarlett_master.exe";
    static Window window;
    static bool preview, settings, running;
    static IntPtr handle;
    static Process launcher;

    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] static extern bool IsIconic(IntPtr h);
    [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr h, int n);
    [DllImport("kernel32.dll")] static extern bool GlobalMemoryStatusEx([In,Out] ulong[] memory);

    static T Get<T>(string key) where T:class { return (T)window.FindName(key); }
    static Button Button(string key) { return Get<Button>(key); }
    static void Text(string key, string text) { Get<TextBlock>(key).Text = text; }
    static Brush Brush(string color) { return (Brush)new BrushConverter().ConvertFromString(color); }
    static void Notify(string msg) { MessageBox.Show(window, msg, "FernetLarp", MessageBoxButton.OK, MessageBoxImage.Information); }
    static void Open(string path) {
        if (Directory.Exists(path)) Process.Start("explorer.exe", "\"" + path + "\"");
        else if (File.Exists(path)) Process.Start("notepad.exe", "\"" + path + "\"");
        else Notify("Todavía no existe ese registro o carpeta.");
    }

    static bool Configured() {
        try { return File.Exists(Game) && File.Exists(Path.Combine(File.ReadAllText(Game).Trim(), TitleFile)); }
        catch (Exception) { return false; }
    }
    static bool Configure() {
        var picker = new Microsoft.Win32.OpenFileDialog {
            Title = "Seleccioná el ejecutable de tu instalación", Filter = "Ejecutable|" + TitleFile };
        if (picker.ShowDialog(window) != true) return false;
        if (!String.Equals(Path.GetFileName(picker.FileName), TitleFile, StringComparison.OrdinalIgnoreCase)) {
            Notify("Elegí " + TitleFile); return false;
        }
        File.WriteAllText(Game, Path.GetDirectoryName(picker.FileName), new System.Text.UTF8Encoding(true));
        return true;
    }

    static void LoadOptions() {
        Array.Clear(saved,0,8);
        if(!File.Exists(Options)) return;
        foreach(var line in File.ReadAllLines(Options)) {
            var pair=line.Split(';','#')[0].Split('=');
            if(pair.Length!=2)continue;
            int i=Array.IndexOf(keys,pair[0].Trim().ToLowerInvariant());
            if(i<0)continue;
            string value=pair[1].Trim().ToLowerInvariant();
            int n=Array.IndexOf(values[i],value);
            if(n<0 && i==6 && Regex.IsMatch(value,@"^[1-9]\d{0,6}$")){
                Array.Resize(ref values[i],values[i].Length+1);
                Array.Resize(ref labels[i],labels[i].Length+1);
                n=values[i].Length-1;values[i][n]=value;labels[i][n]=value+" MiB";
            }
            if(n>=0)saved[i]=n;
        }
    }

    static void SaveOptions() {
        var lines=new List<string>();
        if(File.Exists(Options))lines.AddRange(File.ReadAllLines(Options));
        for(int i=0;i<keys.Length;i++) {
            string value=keys[i]+" = "+values[i][draft[i]];
            bool found=false;
            for(int n=0;n<lines.Count;n++){
                if(!Regex.IsMatch(lines[n],@"^\s*"+keys[i]+@"\s*=",RegexOptions.IgnoreCase)) continue;
                int pos=lines[n].IndexOfAny(new[]{';','#'});
                lines[n]=value+(pos>=0?"  "+lines[n].Substring(pos):"");
                found=true;
            }
            if(!found)lines.Add(value);
        }
        var tmp=Options+"."+Guid.NewGuid().ToString("N")+".tmp";
        File.WriteAllLines(tmp,lines,new System.Text.UTF8Encoding(true));
        if(File.Exists(Options))File.Replace(tmp,Options,null);
        else File.Move(tmp,Options);
        LoadOptions(); Menu("Home"); Refresh();
    }

    static void Edit(int i,int direction){
        draft[i]=(draft[i]+values[i].Length+direction)%values[i].Length;
        if(i==7 && draft[7]==1)draft[6]=0;
        if(i==6 && draft[6]!=0)draft[7]=0;
        Paint();
    }

    static void Paint(){
        for(int i=0;i<8;i++)fields[i].Content=labels[i][draft[i]];
        Text("Hint",draft[7]==1?"Experimental. Amplía el límite de 2304 MiB si hay suficiente RAM disponible.":
            draft[5]>4?"Más hilos pueden aumentar el consumo de RAM durante la compilación.":
            "Usá las flechas para cambiar los valores. Restablecer recupera el perfil inicial.");
    }

    static void SetupEditor(){
        for(int k=0;k<8;k++){
            int i=k;
            var row=new StackPanel{Margin=new Thickness(0,0,12,4)};
            row.Children.Add(new TextBlock{Text=titles[i],FontSize=13,Foreground=Brush("#D6D3E6"),Margin=new Thickness(2,0,0,5)});
            var grid=new Grid{Height=38};
            grid.Children.Add(new Border{CornerRadius=new CornerRadius(7),Background=Brush("#29293B")});
            fields[i]=new Button{Padding=new Thickness(0),Margin=new Thickness(42,0,42,0)};
            fields[i].Click+=(s,e)=>Edit(i,1);
            grid.Children.Add(fields[i]);
            foreach(int dir in new[]{-1,1}){
                var arrow=new Button{Content=dir<0?"‹":"›",Foreground=Brush("#FFAB91"),FontSize=24,
                    Width=42,Padding=new Thickness(0),ToolTip=titles[i],HorizontalAlignment=dir<0?HorizontalAlignment.Left:HorizontalAlignment.Right};
                arrow.Click+=(s,e)=>Edit(i,dir);
                grid.Children.Add(arrow);
            }
            row.Children.Add(grid);Get<System.Windows.Controls.Primitives.UniformGrid>("Fields").Children.Add(row);
        }
        Button("Choose").Click+=(s,e)=>Configure();
        Button("Cancel").Click+=(s,e)=>Menu("Home");
        Button("Reset").Click+=(s,e)=>{Array.Clear(draft,0,8);Paint();};
        Button("Save").Click+=(s,e)=>SaveOptions();
    }

    static void Menu(string page) {
        settings = page == "Settings";
        bool home = page == "Home";
        Get<StackPanel>("Panel").Visibility = page=="Logs" ? Visibility.Visible : Visibility.Collapsed;
        Get<Border>("Editor").Visibility = settings ? Visibility.Visible : Visibility.Collapsed;
        Get<StackPanel>("Hero").Visibility = home ? Visibility.Visible : Visibility.Collapsed;
        foreach (var id in new[]{"Home","Settings","Logs"})
            Button(id).Foreground = Brush(page == id ? "#FFAA93" : "#EEEEF5");
        if (home) return;
        if(settings){LoadOptions();Array.Copy(saved,draft,8);Paint();return;}
        Text("Heading","Registros");
        Text("Sub","Diagnóstico de Key Lento en esta PC.");
        var labels = new[]{"Registro del juego","Sesiones y memoria","Carpeta de datos"};
        var details = new[]{"Abrir play.log","Ver registros y muestras de RAM","Configuración y guardados locales"};
        for (int i=0; i<3; i++) {
            var row = new Grid{Width=376};
            var stack = new StackPanel{VerticalAlignment=VerticalAlignment.Center};
            stack.Children.Add(new TextBlock{Text=labels[i],FontSize=18,FontWeight=FontWeights.Bold});
            stack.Children.Add(new TextBlock{Text=details[i],FontSize=13,Foreground=Brush("#C6C5D2"),Margin=new Thickness(0,3,0,0)});
            row.Children.Add(stack);
            row.Children.Add(new TextBlock{Text="\uE76C",
                FontFamily=new FontFamily("Segoe MDL2 Assets"),FontSize=18,VerticalAlignment=VerticalAlignment.Center,
                HorizontalAlignment=HorizontalAlignment.Right,Foreground=Brush("#FFAF94")});
            Button("P"+i).Content = row;
        }
    }

    static void Select(int i) { Open(Local(new[]{@"logs\play.log","logs","data"}[i])); }

    static void Refresh() {
        var m = new ulong[8]; m[0]=64;
        if (GlobalMemoryStatusEx(m) && m[1]>0) {
            Text("Ram",(m[2]/1073741824.0).ToString("0.0")+" GiB");
            var bar=Get<Border>("Bar"); bar.Width=86.0*m[2]/m[1];
            bar.Background=Brush(m[2]<(2UL<<30)?"#FF967A":"#77DECD");
        }
        running=false; handle=IntPtr.Zero;
        if (!preview) foreach (var p in Process.GetProcessesByName("larp")) using (p) {
            try {
                if (p.HasExited) continue;
                handle=p.MainWindowHandle; running=true;
            } catch (InvalidOperationException) {} catch (System.ComponentModel.Win32Exception) {}
        }
        if (launcher!=null && launcher.HasExited) {
            int code=launcher.ExitCode; launcher.Dispose(); launcher=null;
            if (code!=0) Notify("La sesión terminó con código "+code+". Revisá Registros para ver el motivo.");
        }
        bool loading = (launcher!=null || running) && handle==IntPtr.Zero;
        bool ready=preview || Configured();
        Text("Choice","Key Lento"); Text("Version","RAM ligera  ·  Fix 27224");
        Text("Details", labels[0][saved[0]]+"   ·   "+labels[1][saved[1]]+"   ·   FSR "+labels[2][saved[2]]+(saved[3]==1?" ×2":""));
        Text("State",loading?"Iniciando…":running?"En ejecución":ready?"Listo para jugar":"Falta configurar");
        Get<System.Windows.Shapes.Ellipse>("Dot").Fill=Brush(ready?"#76DFBA":"#FF967A");
        Button("Play").IsEnabled=!loading;
        Text("Action",loading?"Iniciando…":running?"Volver al juego":ready?"Jugar":"Configurar");
        Text("Glyph","\uE768");
    }

    static void Play() {
        Refresh();
        if (!Button("Play").IsEnabled) return;
        if (running) { if (IsIconic(handle)) ShowWindow(handle,9); SetForegroundWindow(handle); return; }
        if (!Configured()) { Configure(); Refresh(); return; }
        if (!File.Exists(Script) || !File.Exists(Local(@"bin\larp.exe"))) {
            Notify("Volvé a ejecutar Preparar-RX6600.ps1 desde el repositorio."); return;
        }
        var args="-NoProfile -ExecutionPolicy Bypass -File \""+Script+"\" -SeriesS";
        launcher=Process.Start(new ProcessStartInfo(Path.Combine(Environment.SystemDirectory,@"WindowsPowerShell\v1.0\powershell.exe"),args){
            WorkingDirectory=Root,UseShellExecute=false,CreateNoWindow=true});
        Refresh();
    }

    static Stream Resource(string name) { return Assembly.GetExecutingAssembly().GetManifestResourceStream(name); }
    [STAThread] static int Main(string[] args) {
        preview=Array.IndexOf(args,"--preview")>=0;
        var app=new Application();
        app.DispatcherUnhandledException+=(s,e)=>{Notify(e.Exception.Message);e.Handled=true;};
        using(var stream=Resource("Home.xaml")) window=(Window)XamlReader.Load(stream);
        using(var data=Resource("coast.png")) {
            var img=new BitmapImage(); img.BeginInit(); img.StreamSource=data; img.CacheOption=BitmapCacheOption.OnLoad;
            img.EndInit(); img.Freeze(); Get<Image>("Art").Source=img;
        }
        double scale=Math.Min(1,Math.Min(SystemParameters.WorkArea.Width/1140,SystemParameters.WorkArea.Height/710));
        window.Width=1120*scale; window.Height=690*scale;
        Get<Grid>("Top").MouseLeftButtonDown+=(s,e)=>{if(e.ButtonState==MouseButtonState.Pressed)window.DragMove();};
        Button("Close").Click+=(s,e)=>window.Close();
        Button("Min").Click+=(s,e)=>window.WindowState=WindowState.Minimized;
        Button("Folder").Click+=(s,e)=>Open(Root);
        Button("Play").Click+=(s,e)=>Play();
        foreach(string id in new[]{"Home","Settings","Logs","Back","Switch"})
            Button(id).Click+=(s,e)=>Menu(id=="Back"?"Home":id=="Switch"?"Settings":id);
        for(int j=0;j<3;j++){int i=j;Button("P"+i).Click+=(s,e)=>Select(i);}
        window.KeyDown+=(s,e)=>{if(e.Key==Key.Escape)Menu("Home");};
        SetupEditor(); LoadOptions(); Refresh(); Menu("Home");
        if(preview && Array.IndexOf(args,"--test-settings")>=0) {
            if (!File.Exists(Local(".test-profile"))) return 3;
            Menu("Settings");
            for(int i=0;i<8;i++)Edit(i,1);
            SaveOptions();
            if(saved[6]!=0 || saved[7]!=1 || saved[5]!=1 || saved[1]!=1)return 4;
            Menu("Settings"); Edit(6,1);
            if(draft[7]!=0)return 5;
            Button("Reset").RaiseEvent(new RoutedEventArgs(System.Windows.Controls.Button.ClickEvent));
            foreach(var item in draft)if(item!=0)return 6;
            Menu("Home");
            return 0;
        }
        if(preview) {
            foreach(string view in new[]{"Home","Settings","Logs"}) {
                Menu(view); var grid=(FrameworkElement)window.Content;
                grid.Measure(new Size(1120,690)); grid.Arrange(new Rect(0,0,1120,690)); grid.UpdateLayout();
                var bmp=new RenderTargetBitmap(1120,690,96,96,PixelFormats.Pbgra32); bmp.Render(grid);
                var enc=new PngBitmapEncoder(); enc.Frames.Add(BitmapFrame.Create(bmp));
                using(var f=File.Create(Local(view+".png")))enc.Save(f);
            }
            return 0;
        }
        var timer=new DispatcherTimer{Interval=TimeSpan.FromSeconds(3)};
        timer.Tick+=(s,e)=>Refresh(); timer.Start();
        return app.Run(window);
    }
}
