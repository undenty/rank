import Foundation

/// A stock text-to-image graph so the app is usable before you've exported
/// anything. It matches ComfyUI's own default workflow, so the checkpoint name
/// may need pointing at a model you actually have installed.
enum SampleWorkflow {
    static let textToImage: [String: JSONValue] = decode(json)

    private static func decode(_ text: String) -> [String: JSONValue] {
        guard let data = text.data(using: .utf8),
              let value = try? JSONDecoder().decode(JSONValue.self, from: data),
              let object = value.objectValue
        else { return [:] }
        return object
    }

    private static let json = """
    {
      "3": {
        "class_type": "KSampler",
        "_meta": { "title": "Sampler" },
        "inputs": {
          "seed": 156680208700286,
          "steps": 20,
          "cfg": 8.0,
          "sampler_name": "euler",
          "scheduler": "normal",
          "denoise": 1.0,
          "model": ["4", 0],
          "positive": ["6", 0],
          "negative": ["7", 0],
          "latent_image": ["5", 0]
        }
      },
      "4": {
        "class_type": "CheckpointLoaderSimple",
        "_meta": { "title": "Checkpoint" },
        "inputs": { "ckpt_name": "v1-5-pruned-emaonly.safetensors" }
      },
      "5": {
        "class_type": "EmptyLatentImage",
        "_meta": { "title": "Canvas" },
        "inputs": { "width": 512, "height": 512, "batch_size": 1 }
      },
      "6": {
        "class_type": "CLIPTextEncode",
        "_meta": { "title": "Positive Prompt" },
        "inputs": {
          "text": "beautiful scenery nature glass bottle landscape, purple galaxy bottle",
          "clip": ["4", 1]
        }
      },
      "7": {
        "class_type": "CLIPTextEncode",
        "_meta": { "title": "Negative Prompt" },
        "inputs": { "text": "text, watermark", "clip": ["4", 1] }
      },
      "8": {
        "class_type": "VAEDecode",
        "_meta": { "title": "Decode" },
        "inputs": { "samples": ["3", 0], "vae": ["4", 2] }
      },
      "9": {
        "class_type": "SaveImage",
        "_meta": { "title": "Save" },
        "inputs": { "filename_prefix": "ComfyPocket", "images": ["8", 0] }
      }
    }
    """
}
