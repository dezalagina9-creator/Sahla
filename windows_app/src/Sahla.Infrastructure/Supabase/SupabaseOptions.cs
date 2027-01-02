namespace Sahla.Infrastructure.Supabase;

/// إعدادات الاتصال. الرابط والمفتاح العام (anon / publishable) فقط، مفتاح service_role ممنوع تمامًا في التطبيق.
/// تقدر تغيّرهم بمتغيرات البيئة SAHLA_SUPABASE_URL و SAHLA_SUPABASE_KEY.
public sealed record SupabaseOptions(string Url, string AnonKey)
{
    public static SupabaseOptions FromEnvironment() => new(
        (Environment.GetEnvironmentVariable("SAHLA_SUPABASE_URL") ?? "https://vkauznevqsxwbwwlaptv.supabase.co").TrimEnd('/'),
        Environment.GetEnvironmentVariable("SAHLA_SUPABASE_KEY") ?? "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InZrYXV6bmV2cXN4d2J3d2xhcHR2Iiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTc3MTIzMDAsImV4cCI6MjExMzI4ODMwMH0.46Jqi6SDLH5DBoPfGTyNkAG3iEl7TMidBmuRBLdnpQ0");
}
