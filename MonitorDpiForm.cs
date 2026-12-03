using System;
using System.Drawing;
using System.Runtime.InteropServices;
using System.Windows.Forms;

namespace FvdSync
{
    public sealed class MonitorDpiForm : Form
    {
        private const int LogicalDpi = 96;
        private const int WmDpiChanged = 0x02E0;
        private const uint NoZOrder = 0x0004;
        private const uint NoActivate = 0x0010;
        private int dpi = LogicalDpi;
        private Font scaledFont;

        public int MonitorDpi { get { return dpi; } }
        public event EventHandler MonitorDpiChanged;

        public MonitorDpiForm()
        {
            AutoScaleMode = AutoScaleMode.None;
            UpdateFont();
        }

        protected override void OnHandleCreated(EventArgs e)
        {
            base.OnHandleCreated(e);
            ApplyDpi((int)GetDpiForWindow(Handle));
        }

        protected override void WndProc(ref Message message)
        {
            if (message.Msg != WmDpiChanged)
            {
                base.WndProc(ref message);
                return;
            }

            // Windows PowerShell hosts WinForms without the .NET Framework DPI app settings.
            // Handle the per-monitor message once and use the window rectangle suggested by Windows.
            ApplyDpi(unchecked((int)message.WParam.ToInt64()) & 0xffff);
            var bounds = (NativeRect)Marshal.PtrToStructure(message.LParam, typeof(NativeRect));
            SetWindowPos(Handle, IntPtr.Zero, bounds.Left, bounds.Top,
                bounds.Right - bounds.Left, bounds.Bottom - bounds.Top, NoZOrder | NoActivate);
            message.Result = IntPtr.Zero;
        }

        private void ApplyDpi(int nextDpi)
        {
            if (nextDpi <= 0 || nextDpi == dpi)
                return;

            var scale = (float)nextDpi / dpi;
            var client = ScaleSize(ClientSize, scale);
            var minimum = ScaleSize(MinimumSize, scale);
            dpi = nextDpi;

            SuspendLayout();
            try
            {
                Scale(new SizeF(scale, scale));
                MinimumSize = minimum;
                ClientSize = client;
                UpdateFont();
                var changed = MonitorDpiChanged;
                if (changed != null)
                    changed(this, EventArgs.Empty);
            }
            finally
            {
                ResumeLayout(true);
            }
        }

        private static Size ScaleSize(Size size, float scale)
        {
            return new Size((int)Math.Round(size.Width * scale), (int)Math.Round(size.Height * scale));
        }

        private void UpdateFont()
        {
            var previous = scaledFont;
            // Nine points correspond to twelve device pixels at 96 DPI.
            scaledFont = new Font("Microsoft YaHei UI", 12f * dpi / LogicalDpi, FontStyle.Regular, GraphicsUnit.Pixel);
            Font = scaledFont;
            if (previous != null)
                previous.Dispose();
        }

        protected override void Dispose(bool disposing)
        {
            base.Dispose(disposing);
            if (disposing && scaledFont != null)
            {
                scaledFont.Dispose();
                scaledFont = null;
            }
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct NativeRect
        {
            public int Left, Top, Right, Bottom;
        }

        [DllImport("user32.dll")]
        public static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);

        [DllImport("user32.dll")]
        private static extern uint GetDpiForWindow(IntPtr window);

        [DllImport("user32.dll")]
        private static extern bool SetWindowPos(IntPtr window, IntPtr insertAfter, int x, int y, int width, int height, uint flags);
    }
}
