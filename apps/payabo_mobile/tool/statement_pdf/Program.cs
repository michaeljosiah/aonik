using System.Text.Json;

using UglyToad.PdfPig;
using UglyToad.PdfPig.DocumentLayoutAnalysis.WordExtractor;

// Only stdin and stdout cross the process boundary. Never log document content.
try
{
    using var input = Console.OpenStandardInput();
    using var data = new MemoryStream();
    byte[] buffer = new byte[65536];
    int count;
    while ((count = input.Read(buffer)) > 0)
    {
        if (data.Length + count > 20 * 1024 * 1024) return 2;
        data.Write(buffer, 0, count);
    }
    data.Position = 0;
    using var document = PdfDocument.Open(data);
    if (document.NumberOfPages is < 1 or > 100) return 2;
    long size = 0;
    using var writer = new Utf8JsonWriter(Console.OpenStandardOutput());
    writer.WriteStartArray();
    foreach (var page in document.GetPages())
    {
        writer.WriteStartArray();
        if (page.Letters.Count > 60000) return 2;
        foreach (var word in page.GetWords(NearestNeighbourWordExtractor.Instance))
        {
            size += word.Text.Length + 32;
            if (size > 8000000) return 2;
            var box = word.BoundingBox;
            writer.WriteStartArray();
            writer.WriteNumberValue(Math.Round(box.Left, 2));
            writer.WriteNumberValue(Math.Round(box.Right, 2));
            writer.WriteNumberValue(Math.Round(page.Height - box.Bottom, 2));
            writer.WriteStringValue(word.Text);
            writer.WriteEndArray();
        }
        writer.WriteEndArray();
    }
    writer.WriteEndArray();
    return 0;
}
catch (Exception)
{
    return 1;
}
